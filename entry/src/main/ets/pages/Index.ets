import { PlatformAuthError, promptBeforeParse } from '../core/PlatformAuth';
import { selectAppearance } from '../entryability/EntryAbility';
import { displayBytes } from '../core/TransferSpeed';
import { ErrorRow, Issue, issueTitle } from '../core/ErrorJournal';
import { appLog } from '../platform/AppLog';
import { AppAnnouncement, initAnnouncements, refreshAnnouncements, nextAnnouncement, resetAnnouncementOpen, acknowledgeAnnouncement } from '../platform/Announcements';
import { initMetricsReporter, reportActiveUser, reportSuccessfulParse, stopMetricsReporter } from '../platform/MetricsReporter';
import { FeatureUnavailableError } from '../core/FeaturePolicy';
import { featureDisabled, initRemoteFeatures, refreshRemoteFeatures } from '../platform/RemoteFeatures';
import { DOWNLOAD_LIVE_VIEW_ENABLED } from '../platform/LiveProgress';
import { webview } from '@kit.ArkWeb';
import { deviceInfo, pasteboard } from '@kit.BasicServicesKit';
import { SymbolGlyphModifier } from '@kit.ArkUI';
import { preferences } from '@kit.ArkData';
import { hdsEffect, hdsMaterial, HdsTabs, DividerMode, HdsSideMenu, HdsSideMenuMainItem } from '@kit.UIDesignKit';
import { isNetdisk, classifyLink, platformLabel } from '../providers/Provider';
import { common } from '@kit.AbilityKit';
import { DownloadService } from '../services/DownloadService';
import { DownloadTask, HistoryEntry, TaskState, Snapshot, summarize, TransferSpec, BatchSummary, groupBatches } from '../core/Models';
import { isLikelyAlbumMediaPath } from '../core/MediaFormat';
import { CloudTree, CloudNode, CloudCanceled } from '../providers/CloudScan';
import { resolveInputBatch } from '../platform/LinkResolver';
import { parseInputs } from '../core/ShareText';
import { hasIncomingShare, takeIncomingShare } from '../platform/IncomingShare';
import { RecoveryPlan } from '../core/Recovery';
import { Tokens as T, ThemePalette, palette, transparentTint } from '../design/Tokens';
import { LiquidButton } from '../design/LiquidButton';
import { ControlSurface, PanelSurface, MenuSurface } from '../design/SystemMaterials';
import { setDouyinExtractor, pollStatus, DOUYIN_HOOK_JS, DOUYIN_READY_JS, DOUYIN_EXTRACT_JS, DOUYIN_DIAG_JS, DOUYIN_TIMEOUT_MS, DOUYIN_SWITCH_MOBILE_MS } from '../platform/DouyinWeb';
import { ACCOUNT_OPTIONS, AccountOption, findAccountOption, mergeCookieStrings, isCookieComplete, hasCookieKey, initAccounts, getAccountCookie, hasAccountCookie, setAccountCookie, clearAccountCookie } from '../platform/AccountStore';
import { initHuaweiAccount, isHuaweiSignedIn, maskedHuaweiId, getHuaweiAccount, getHuaweiAvatarSource, signInHuawei, signOutHuawei } from '../platform/HuaweiAccount';
import {
  initPasteboardWatcher,
  isAutoClipboardEnabled,
  setAutoClipboardEnabled,
  readClipboardOnUserAction,
  detectClipboardLinks,
  ClipboardMatch,
  resetLastPrompted,
  shouldPromptClipboardAfterResolve,
  markClipboardPrompted
} from '../platform/PasteboardWatcher';
import {
  getCurrentAppVersion,
  getCachedRequiredUpdate,
  UpdateCheckResult,
  initUpdateChecker,
  checkForAppUpdate,
  snoozeUpdateThreeDays,
  openUpdateDownloadPage,
  DEFAULT_DOWNLOAD_PAGE
} from '../platform/UpdateChecker';

// 部分设备即使报告支持系统材质，也可能不绘制自定义弹窗的背景。
// 保留不透明的内容底板，HDS 光效只作用于边缘。
@Extend(Column)
function dialogPanel(colors: ThemePalette) {
  .backgroundColor(colors.surface)
  .border({ width: 1, color: colors.cardBorder })
  .borderRadius(T.radius)
  .shadow({ radius: 28, color: colors.cardShadow, offsetY: 10 })
  .visualEffect(
    new hdsEffect.HdsEffectBuilder()
      .pointLight({ illuminatedType: hdsEffect.PointLightIlluminatedType.BORDER })
      .buildEffect()
  )
}

@Entry
@Component
struct Index {
  @StorageProp('appearance') appearance: number = 0;
  @StorageProp('darkMode') darkMode: boolean = true;
  @StorageProp('safeTopPx') safeTopPx: number = 0;
  @StorageProp('safeBottomPx') safeBottomPx: number = 0;
  @StorageLink('pendingTab') @Watch('onPendingTab') pendingTab: number = -1;
  @State tab: number = 0;
  @State wide: boolean = false;
  @State private shortWindow: boolean = false;
  @StorageProp('portraitWindow') portrait: boolean = false;
  private readonly dockHeight: number = 62;
  private readonly dockIcons: Resource[] = [
    $r('sys.symbol.house'), $r('sys.symbol.arrow_down_circle'), $r('sys.symbol.folder'),
    $r('sys.symbol.person_crop_circle_fill'), $r('sys.symbol.gearshape')
  ];
  @State liveBytes: Map<string, number> = new Map<string, number>();
  private runningRows: DownloadTask[] = [];
  private progressTimer: number = -1;
  private pageVisible: boolean = false;
  @State rows: DownloadTask[] = [];
  @State historyList: HistoryEntry[] = [];
  @State stats: Snapshot = new Snapshot();
  @State input: string = '';
  @State notice: string = '';
  @State noticeError: boolean = false;
  @State featureServerBusy: boolean = false;
  @State errorOpen: boolean = false;
  @State errorHistory: boolean = false;
  @State errorRows: ErrorRow[] = [];
  @State confirmLogClear: boolean = false;
  @State copiedCode: string = '';
  @State ready: boolean = false;
  @State busy: boolean = false;
  @State cloudLabel: string = '';
  @State cloudStack: CloudNode[] = [];
  @State cloudRows: CloudNode[] = [];
  @State cloudChosen: CloudNode[] = [];
  @State cloudHint: string = '';
  @State cloudPage: number = 0;
  @State cloudLoading: boolean = false;
  private cloudTree: CloudTree | undefined = undefined;
  private cloudFinish: ((rows: CloudNode[]) => void) | undefined = undefined;
  private cloudGeneration: number = 0;
  @State previewOpen: boolean = false;
  @State previewScanned: number = 0;
  @State previewReady: number = 0;
  @State previewRenamed: number = 0;
  @State previewConflicts: number = 0;
  @State previewItems: TransferSpec[] = [];
  @State previewFolders: string[] = [];
  @State previewActiveFolder: string = '';
  @State previewPage: number = 0;
  @State previewQuery: string = '';
  @State selectedPaths: string[] = [];
  @State inputCount: number = 0;
  @State inputTags: string[] = [];
  @State diskIndexes: number[] = [];
  @State diskPage: number = 0;
  @State diskLabels: string[] = [];
  @State extractCodes: string[] = [];
  @State detectedCodes: string[] = [];
  @State filter: number = 0;
  @State batch: string = '';
  @State page: number = 0;
  @State batches: BatchSummary[] = [];
  @State peekId: string = '';
  @State fileSubTab: number = 0; // 0: 已下载文件, 1: 下载历史
  @State confirmDeleteId: string = '';
  @State systemDirReady: boolean = false;
  @State storagePath: string = '正在初始化存储目录…';
  @State liveOn: boolean = true;
  @State liveLabel: string = '已开启';
  @State totalSpeed: number = 0;
  @State maxThreads: number = 8;
  @State autoSaveAlbumOn: boolean = false;
  @State albumPermOpen: boolean = false;
  private albumPrompted: boolean = false;
  @State videoQuality: string = 'highest';
  @State hwSignedIn: boolean = false;
  @State hwUserLabel: string = '';
  @State hwNickName: string = '';
  @State hwAvatarSrc: string = '';
  @State hwProfileAuth: boolean = false;
  @State hwSyncedLabel: string = '';
  @State hwCloudReady: boolean = false;
  @State hwCloudHint: string = '';
  @State hwLoginConfirmOpen: boolean = false;
  @State authPromptOpen: boolean = false;
  @State authTargetKey: string = '';
  @State optionalBiliLogin: boolean = false;
  private guestBiliInput: string = '';
  private resumeAuthInput: string = '';
  private resumeShareDownload: boolean = false;
  private readingShare: boolean = false;
  private pastedTextPending: boolean = false;
  @State authTargetLabel: string = '';
  @State announcementOpen: boolean = false;
  @State announcementTitle: string = '';
  @State announcementBody: string = '';
  private announcementItem: AppAnnouncement | undefined = undefined;
  @State clipOpen: boolean = false;
  @State clipPermOpen: boolean = false;
  @State clipText: string = '';
  @State clipCount: number = 0;
  @State clipTags: string[] = [];
  @State autoClipOn: boolean = false;
  @State labels: string[] = ['首页', '下载', '文件', '账号', '设置'];
  @State inputFocused: boolean = false;
  @State accountVersion: number = 0;
  @State authorizedAccountKeys: string[] = [];
  // 官方网页登录截取 Cookie 弹窗（仅用于账号登录，不用于浏览/网页下载）。
  @State loginOpen: boolean = false;
  @State loginKey: string = '';
  @State loginLabel: string = '';
  @State loginUrl: string = '';
  @State loginHint: string = '';
  @State contactOpen: boolean = false;
  @State qqWelcomeOpen: boolean = false;
  @State updateOpen: boolean = false;
  private readonly displayVersion: string = getCurrentAppVersion().versionName;
  @State updateChecking: boolean = false;
  private automaticUpdateChecking: boolean = false;
  @State updateRequired: boolean = false;
  @State updateCheckHint: string = '';
  private lastUpdateCheckAt: number = 0;
  private lastOfferedVersion: number = 0;
  @State updateLatestName: string = '';
  @State updateNotes: string = '';
  @State updateUrl: string = DEFAULT_DOWNLOAD_PAGE;
  // 弹窗排队系统：同一时刻只展示一个顶层弹窗，用户确认或关闭后自动弹出队列中的下一个。
  private activeModal: string = '';
  private modalQueue: string[] = [];
  private modalDrainTimer: number = -1;
  private loginUserAgent: string = '';
  private loginVisitedUrls: string[] = [];
  private loginPollTimer: number = -1;
  private loginGuestBaseline: string = '';
  private loginBaselineCaptured: boolean = false;
  private loginLastCandidate: string = '';
  private loginStableCount: number = 0;
  private loginSaving: boolean = false;
  private loginController: webview.WebviewController = new webview.WebviewController();
  private service: DownloadService | undefined = undefined;
  private hostContext: common.UIAbilityContext | undefined = undefined;
  private timer: number = -1;
  private refreshing: boolean = false;
  private autoSyncBusy: boolean = false;
  private autoSyncTimer: number = -1;
  private autoSyncInterval: number = -1;
  private lastAutoSyncAt: number = 0;
  private specs: TransferSpec[] = [];
  // 隐藏抖音解析组件（对应 YunX HeadlessWebView：透明、不可点击，不向用户展示浏览器）。
  @State dyActive: boolean = false;
  private dySrc: string = '';
  private dyController: webview.WebviewController = new webview.WebviewController();
  private dyBusy: boolean = false;
  private dyCancel: (() => void) | undefined = undefined;
  private dyPollNow: (() => void) | undefined = undefined;
  private readonly douyinScripts: Array<ScriptItem> = [{ script: DOUYIN_HOOK_JS, scriptRules: ['*'] }];

  aboutToAppear(): void {
    setDouyinExtractor(
      (url: string, fallbackMobileUrl?: string): Promise<string> => this.extractDouyin(url, fallbackMobileUrl),
      (): void => { if (this.dyCancel) this.dyCancel(); }
    );
    this.consumePendingTab();
    this.init();
  }

  onPageHide(): void {
    this.pageVisible = false;
    resetAnnouncementOpen();
    appLog.listen();
    this.updateProgressTimer();
  }

  onPageShow(): void {
    this.pageVisible = true;
    appLog.listen(() => { this.refreshErrors(); });
    this.drainModalQueue();
    this.updateProgressTimer();
    this.consumePendingTab();
    if (this.ready || this.updateRequired) this.refreshUpdatePolicy(this.updateRequired);
    if (this.ready) {
      this.refreshFeatures();
      this.checkAnnouncements();
      reportActiveUser(getHuaweiAccount().unionId);
      this.checkClipboard();
      this.scheduleAutoSync(300, false);
      if (this.service) {
        this.service.refreshNotificationState().then(() => {
          if (this.service) this.liveLabel = this.service.liveProgressStatus();
        }).catch(() => {});
      }
    }
  }

  private onPendingTab(): void {
    this.consumePendingTab();
  }

  private consumePendingTab(): void {
    if (this.pendingTab >= 0 && this.pendingTab <= 4) {
      const target = this.pendingTab;
      this.pendingTab = -1;
      this.tab = target;
      this.page = 0;
      if (target === 2) this.fileSubTab = 0;
    }
  }

  private c(): ThemePalette {
    return palette(this.darkMode);
  }

  private safeTop(): number {
    if (this.safeTopPx <= 0) return 0;
    try { return Math.max(0, this.getUIContext().px2vp(this.safeTopPx)); } catch (_) { return 0; }
  }

  private safeBottom(): number {
    if (this.safeBottomPx <= 0) return 0;
    try { return Math.max(0, this.getUIContext().px2vp(this.safeBottomPx)); } catch (_) { return 0; }
  }

  aboutToDisappear(): void {
    this.cloudGeneration++;
    this.closeCloud(false);
    this.onPageHide();
    this.service?.stopWatching();
    setDouyinExtractor(undefined);
    this.stopLoginPoll();
    if (this.modalDrainTimer >= 0) {
      clearTimeout(this.modalDrainTimer);
      this.modalDrainTimer = -1;
    }
    if (this.autoSyncTimer >= 0) {
      clearTimeout(this.autoSyncTimer);
      this.autoSyncTimer = -1;
    }
    if (this.autoSyncInterval >= 0) {
      clearInterval(this.autoSyncInterval);
      this.autoSyncInterval = -1;
    }
    if (this.timer >= 0) clearInterval(this.timer);
    this.timer = -1;
  }

  private setModalFlag(id: string, open: boolean): void {
    if (id === 'errors') this.errorOpen = open;
    if (id === 'clip') this.clipOpen = open;
    else if (id === 'clipPerm') this.clipPermOpen = open;
    else if (id === 'albumPerm') this.albumPermOpen = open;
    else if (id === 'qqWelcome') this.qqWelcomeOpen = open;
    else if (id === 'update') this.updateOpen = open;
    else if (id === 'hwLogin') this.hwLoginConfirmOpen = open;
    else if (id === 'contact') this.contactOpen = open;
    else if (id === 'authPrompt') this.authPromptOpen = open;
    else if (id === 'announcement') this.announcementOpen = open;
  }

  private presentModal(id: string): void {
    this.activeModal = id;
    animateTo({ duration: T.motion, curve: Curve.EaseOut }, () => {
      this.errorOpen = id === 'errors';
      this.clipOpen = id === 'clip';
      this.clipPermOpen = id === 'clipPerm';
      this.albumPermOpen = id === 'albumPerm';
      this.qqWelcomeOpen = id === 'qqWelcome';
      this.updateOpen = id === 'update';
      this.hwLoginConfirmOpen = id === 'hwLogin';
      this.contactOpen = id === 'contact';
      this.authPromptOpen = id === 'authPrompt';
      this.announcementOpen = id === 'announcement';
    });
  }

  private enqueueModal(id: string): void {
    if (!id) return;
    if (this.activeModal === id || this.modalQueue.includes(id)) return;
    if (this.pageVisible && !this.activeModal && !this.loginOpen && this.modalQueue.length === 0) {
      this.presentModal(id);
    } else {
      this.modalQueue.push(id);
    }
  }

  private drainModalQueue(): void {
    if (!this.pageVisible || this.activeModal || this.loginOpen || this.modalQueue.length === 0) return;
    const next = this.modalQueue.shift() || '';
    if (next) this.presentModal(next);
  }

  private closeModal(id: string): void {
    if (this.activeModal !== id) {
      const idx = this.modalQueue.indexOf(id);
      if (idx >= 0) this.modalQueue.splice(idx, 1);
      this.setModalFlag(id, false);
      return;
    }
    this.activeModal = '';
    this.setModalFlag(id, false);
    if (this.modalDrainTimer >= 0) {
      clearTimeout(this.modalDrainTimer);
      this.modalDrainTimer = -1;
    }
    if (!this.loginOpen && this.modalQueue.length > 0) {
      this.modalDrainTimer = setTimeout(() => {
        this.modalDrainTimer = -1;
        this.drainModalQueue();
      }, 180);
    }
  }

  private setNotice(text: string, isError: boolean = false): void {
    this.notice = text;
    this.noticeError = isError;
  }

  private refreshErrors(): void {
    if (!this.pageVisible) return;
    const rows = appLog.list(!this.errorHistory);
    if (rows.length === 0 && !this.errorHistory) return;
    this.errorRows = rows;
    this.enqueueModal('errors');
  }

  private showErrorHistory(): void {
    this.errorHistory = true;
    this.refreshErrors();
  }

  private closeErrors(): void {
    appLog.acknowledge();
    this.closeModal('errors');
    this.errorHistory = false;
    this.confirmLogClear = false;
    this.copiedCode = '';
    this.errorRows = [];
  }

  private async copyErrorCode(code: string): Promise<void> {
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, code));
      this.copiedCode = code;
    } catch (_) {
      this.copiedCode = 'failed';
    }
  }

  private errorTime(at: number): string {
    const date = new Date(at);
    return date.toLocaleDateString() + ' ' + date.toLocaleTimeString();
  }

  private refreshHuaweiState(): void {
    const acc = getHuaweiAccount();
    this.hwSignedIn = isHuaweiSignedIn();
    this.hwUserLabel = maskedHuaweiId();
    this.hwNickName = acc.nickName;
    this.hwAvatarSrc = getHuaweiAvatarSource();
    this.hwProfileAuth = acc.profileAuthorized;
    this.hwCloudReady = this.service ? this.service.isCloudSyncReady() : false;
    this.hwCloudHint = this.service ? this.service.cloudSyncHint() : '等待初始化华为云空间同步';
    const synced = acc.lastSyncedAt;
    this.hwSyncedLabel = synced > 0 ? '自动实时同步 · 上次 ' + this.formatTime(synced) : '自动实时同步已就绪';
  }

  private async checkClipboard(): Promise<void> {
    if (hasIncomingShare() || this.readingShare) return;
    if (featureDisabled('clipboard-auto')) return;
    if (!this.hostContext || this.clipOpen || this.modalQueue.includes('clip') || this.busy) return;
    const match: ClipboardMatch | undefined = await detectClipboardLinks(this.hostContext);
    if (!match || hasIncomingShare() || this.readingShare || featureDisabled('clipboard-auto')) return;
    this.clipText = match.text;
    this.clipCount = match.count;
    this.clipTags = match.platforms;
    this.enqueueModal('clip');
  }

  private acceptClipboard(): void {
    if (!this.pageVisible || this.activeModal !== 'clip' || this.busy) return;
    const text = this.clipText;
    this.closeModal('clip');
    this.selectTab(0);
    this.pastedTextPending = false;
    this.inputChanged(text);
    this.preview();
  }

  private async pasteFromClipboard(): Promise<void> {
    if (!this.hostContext || this.busy) return;
    try {
      const text = await readClipboardOnUserAction(this.hostContext);
      if (!text) {
        this.setNotice('剪贴板中暂无文本内容', true);
        return;
      }
      this.inputChanged(text);
      if (this.inputCount > 0) {
        if (this.promptMissingAccount()) return;
        this.setNotice(`已从剪贴板粘贴并识别到 ${this.inputCount} 个链接`, false);
      } else {
        this.setNotice('已粘贴剪贴板文本，但未识别到有效下载链接', true);
      }
    } catch (e) {
      appLog.report(Issue.Clipboard, e as Object);
      this.setNotice((e as Error).message || '读取剪贴板失败，请手动长按输入框粘贴', true);
    }
  }

  private async toggleAutoClipboard(): Promise<void> {
    if (!this.hostContext) return;
    const next = !this.autoClipOn;
    const ok = await setAutoClipboardEnabled(this.hostContext, next);
    this.autoClipOn = isAutoClipboardEnabled();
    if (next && !ok) {
      this.setNotice('未获得剪贴板读取权限，剪贴板自动识别保持关闭', true);
    } else if (ok) {
      this.setNotice('已开启剪贴板自动识别，切回应用时将自动检测链接', false);
    } else {
      this.setNotice('已关闭剪贴板自动识别', false);
    }
  }

  private dismissClipboard(): void {
    this.closeModal('clip');
  }

  private async acceptClipboardPermPrompt(): Promise<void> {
    await markClipboardPrompted();
    this.closeModal('clipPerm');
    if (!this.hostContext) return;
    const enabled = await setAutoClipboardEnabled(this.hostContext, true);
    this.autoClipOn = isAutoClipboardEnabled();
    if (enabled) {
      this.setNotice('已开启剪贴板自动识别，下次复制分享链接切回即自动检测', false);
    } else {
      this.setNotice('未获得剪贴板权限，后续可随时在「设置」中开启', true);
    }
  }

  private async dismissClipboardPermPrompt(): Promise<void> {
    await markClipboardPrompted();
    this.closeModal('clipPerm');
  }

  private async markAlbumPrompted(): Promise<void> {
    this.albumPrompted = true;
    if (!this.hostContext) return;
    try {
      const pref = await preferences.getPreferences(this.hostContext, 'flowget_onboarding');
      await pref.put('album_prompted', true);
      await pref.flush();
    } catch (_) {}
  }

  private async acceptAlbumPermPrompt(): Promise<void> {
    await this.markAlbumPrompted();
    this.closeModal('albumPerm');
    if (!this.autoSaveAlbumOn) {
      await this.toggleAutoSaveAlbum();
    }
  }

  private async dismissAlbumPermPrompt(): Promise<void> {
    await this.markAlbumPrompted();
    this.closeModal('albumPerm');
  }

  private syncDouyinCookiesToWebView(): void {
    const raw = getAccountCookie('douyin');
    if (!raw) return;
    const origins: string[] = ['https://www.douyin.com', 'https://m.douyin.com', 'https://www.iesdouyin.com'];
    const parts = raw.split(';');
    for (const part of parts) {
      const pair = part.trim();
      if (!pair || pair.indexOf('=') <= 0) continue;
      for (const origin of origins) {
        try {
          webview.WebCookieManager.configCookieSync(origin, `${pair}; Domain=.douyin.com; Path=/; Secure`);
        } catch (_) {}
      }
    }
  }

  private extractDouyin(url: string, fallbackMobileUrl?: string): Promise<string> {
    return new Promise<string>((resolve: (v: string) => void, reject: (e: Error) => void) => {
      if (this.dyBusy) { reject(new Error('抖音解析进行中，请稍候')); return; }
      this.dyBusy = true;
      this.dySrc = url;
      this.dyController = new webview.WebviewController();
      this.dyActive = true;
      this.setNotice('正在本地解析抖音链接…', false);
      const started = Date.now();
      let done = false;
      let polling = false;
      let switched = false;
      let timer = -1;
      const finish = (value: string, error: string): void => {
        if (done) return;
        done = true;
        clearInterval(timer);
        this.dyCancel = undefined;
        this.dyPollNow = undefined;
        try { this.dyController.stop(); } catch (_) {}
        this.dyActive = false;
        this.dySrc = '';
        this.dyBusy = false;
        if (this.notice.startsWith('正在本地解析抖音') || this.notice.startsWith('桌面页未返回详情')) {
          this.notice = '';
        }
        if (error) reject(new Error(error));
        else resolve(value);
      };
      this.dyCancel = (): void => { finish('', '已取消抖音解析'); };
      const poll = async (): Promise<void> => {
        try {
          const rawState = await this.dyController.runJavaScript(DOUYIN_READY_JS);
          if (done) return;
          const st = pollStatus(rawState);
          if (st === 'ready') {
            const out = await this.dyController.runJavaScript(DOUYIN_EXTRACT_JS);
            finish(out, '');
            return;
          }
          if (!switched && fallbackMobileUrl && fallbackMobileUrl !== url &&
            (st === 'stall' || Date.now() - started > DOUYIN_SWITCH_MOBILE_MS)) {
            switched = true;
            this.setNotice('桌面页未返回详情，正在自动切换移动分享页重试…', false);
            try { this.dyController.loadUrl(fallbackMobileUrl); } catch (_) {}
          }
        } catch (_) { /* 页面尚未挂载或正在重载，下次再试 */ }
        finally { polling = false; }
      };
      const triggerPoll = (): void => {
        if (done || polling) return;
        if (Date.now() - started > DOUYIN_TIMEOUT_MS) {
          polling = true;
          this.dyController.runJavaScript(DOUYIN_DIAG_JS).then((diag: string) => {
            finish('', '抖音解析超时（' + diag.replace(/^"|"$/g, '') + '）');
          }).catch(() => {
            finish('', '抖音解析超时（页面未就绪）');
          });
          return;
        }
        polling = true;
        poll();
      };
      this.dyPollNow = triggerPoll;
      timer = setInterval(triggerPoll, 180);
    });
  }

  private async init(): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      this.hostContext = context;
      await initRemoteFeatures(context);
      this.refreshFeatures();
      try {
        await initUpdateChecker(context);
        const cached = getCachedRequiredUpdate();
        if (cached.required) {
          this.applyUpdate(cached);
          this.checkAppUpdate(false);
          return;
        }
      } catch (_) {}
      await initAccounts(context);
      await initHuaweiAccount(context);
      await initAnnouncements(context);
      await initMetricsReporter(context, getHuaweiAccount().unionId);
      await initPasteboardWatcher(context);
      this.autoClipOn = isAutoClipboardEnabled();
      this.refreshHuaweiState();
      this.accountVersion++;
      this.refreshAuthorizedAccounts();
      this.service = new DownloadService(context);
      await this.service.initialize(context);
      this.refreshHuaweiState();
      this.systemDirReady = this.service.isSystemStorage();
      this.storagePath = this.service.storageLabel();
      this.liveOn = this.service.liveProgressEnabled();
      this.liveLabel = this.service.liveProgressStatus();
      this.maxThreads = this.service.getMaxConcurrency();
      this.autoSaveAlbumOn = this.service.autoSaveToAlbumEnabled();
      this.videoQuality = this.service.videoQualityPreference();
      this.totalSpeed = this.service.totalSpeedBps();
      this.ready = true;
      this.checkAnnouncements();
      reportActiveUser(getHuaweiAccount().unionId);
      this.checkAppUpdate(false);
      await this.refresh();
      this.timer = setInterval(() => {
        this.consumeShare();
        this.refresh();
      }, 1000);
      this.autoSyncInterval = setInterval(() => {
        this.scheduleAutoSync(0, false);
        if (this.pageVisible) {
          this.refreshUpdatePolicy();
          this.refreshFeatures();
        }
      }, 45000);
      this.scheduleAutoSync(500, true);
      await this.checkFirstLaunchQqModal(context);
      this.checkClipboard();
    } catch (e) {
      this.checkAppUpdate(false);
      appLog.report(Issue.Startup, e as Object);
      this.setNotice('初始化失败，请重启应用检查存储权限', true);
    }
  }

  private async refreshFeatures(): Promise<void> {
    this.featureServerBusy = !await refreshRemoteFeatures();
    if (featureDisabled('clipboard-auto')) this.closeModal('clip');
  }

  private async checkAnnouncements(): Promise<void> {
    if (!this.pageVisible || !this.ready) return;
    await refreshAnnouncements();
    if (!this.pageVisible || this.announcementItem || this.modalQueue.includes('announcement')) return;
    this.offerNextAnnouncement();
  }

  private offerNextAnnouncement(): void {
    if (!this.pageVisible || this.announcementItem) return;
    const item = nextAnnouncement();
    if (!item) return;
    this.announcementItem = item;
    this.announcementTitle = item.title;
    this.announcementBody = item.body;
    this.enqueueModal('announcement');
  }

  private async confirmAnnouncement(): Promise<void> {
    const item = this.announcementItem;
    if (!item) return;
    await acknowledgeAnnouncement(item);
    this.announcementItem = undefined;
    this.closeModal('announcement');
    this.offerNextAnnouncement();
  }

  private updateProgressTimer(): void {
    if (!this.pageVisible || this.runningRows.length === 0) {
      if (this.progressTimer >= 0) clearInterval(this.progressTimer);
      this.progressTimer = -1;
      if (this.liveBytes.size > 0) this.liveBytes.clear();
      return;
    }
    this.refreshProgress();
    if (this.progressTimer < 0) {
      this.progressTimer = setInterval(() => { this.refreshProgress(); }, 250);
    }
  }

  private refreshProgress(): void {
    if (!this.service) return;
    const next = new Map<string, number>();
    let changed = this.runningRows.length !== this.liveBytes.size;
    for (const task of this.runningRows) {
      const bytes = displayBytes(task.received, this.service.receivedBytes(task.engineId), task.total);
      next.set(task.id, bytes);
      if (this.liveBytes.get(task.id) !== bytes) changed = true;
    }
    if (changed) this.liveBytes = next;
  }

  private shownBytes(t: DownloadTask): number {
    return t.status === TaskState.Running ? (this.liveBytes.get(t.id) ?? t.received) : t.received;
  }

  private syncLocalLists(): void {
    if (!this.service) return;
    this.rows = this.service.list();
    this.runningRows = this.rows.filter((t: DownloadTask) => t.status === TaskState.Running);
    this.updateProgressTimer();
    this.historyList = this.service.history();
    this.stats = summarize(this.rows);
    this.batches = groupBatches(this.rows);
    this.liveOn = this.service.liveProgressEnabled();
    this.liveLabel = this.service.liveProgressStatus();
    this.maxThreads = this.service.getMaxConcurrency();
    this.autoSaveAlbumOn = this.service.autoSaveToAlbumEnabled();
    this.videoQuality = this.service.videoQualityPreference();
    this.totalSpeed = this.service.totalSpeedBps();
  }

  private async refresh(): Promise<void> {
    if (!this.service || this.refreshing || this.busy) return;
    this.refreshing = true;
    try {
      const prevHistCount = this.historyList.length;
      await this.service.tick();
      this.syncLocalLists();
      if (this.historyList.length !== prevHistCount) {
        this.scheduleAutoSync(1200, true);
      }
    } catch (e) {
      appLog.report(Issue.Refresh, e as Object);
      const detail = (e as Error).message;
      this.setNotice(detail ? `任务状态同步失败：${detail}` : '任务状态同步失败，稍后自动重试', true);
    } finally {
      this.refreshing = false;
    }
  }

  private scheduleAutoSync(delayMs: number = 1500, force: boolean = false): void {
    if (!this.ready || !this.service || !isHuaweiSignedIn() || featureDisabled('cloud-sync')) return;
    if (!force && Date.now() - this.lastAutoSyncAt < 8000) return;
    if (this.autoSyncTimer >= 0) {
      clearTimeout(this.autoSyncTimer);
      this.autoSyncTimer = -1;
    }
    this.autoSyncTimer = setTimeout(() => {
      this.autoSyncTimer = -1;
      this.runAutoSync();
    }, Math.max(0, delayMs));
  }

  private async runAutoSync(): Promise<void> {
    if (!this.service || this.autoSyncBusy || featureDisabled('cloud-sync')) return;
    const uid = getHuaweiAccount().unionId;
    if (!uid) return;
    if (this.busy) {
      this.scheduleAutoSync(2000, true);
      return;
    }
    this.autoSyncBusy = true;
    try {
      const report = await this.service.syncHistoryWithAccount(uid);
      this.syncLocalLists();
      this.accountVersion++;
      this.refreshAuthorizedAccounts();
      this.refreshHuaweiState();
      if (report.cloudSynced) {
        this.lastAutoSyncAt = Date.now();
      }
    } catch (e) {
      appLog.report(Issue.Sync, e as Object);
    } finally {
      this.autoSyncBusy = false;
    }
  }

  private clearShareCodes(): void {
    this.diskIndexes = [];
    this.diskLabels = [];
    this.diskPage = 0;
    this.extractCodes = [];
    this.detectedCodes = [];
  }

  private inputChanged(value: string): void {
    // 剪贴板回填后，文本框可能再次回报相同内容。不要重置提取码或关闭预览。
    const normalized = value.replace(/\r\n?/g, '\n');
    if (this.input === normalized) return;
    this.guestBiliInput = '';
    this.input = normalized;
    this.previewOpen = false;
    this.clearShareCodes();
    this.inputCount = 0;
    this.inputTags = [];
    if (!value.trim()) return;
    try {
      const items = parseInputs(normalized);
      const labels: string[] = [];
      const indexes: number[] = [];
      const diskLabels: string[] = [];
      const codes: string[] = [];
      for (let i = 0; i < items.length; i++) {
        const item = items[i];
        const label = platformLabel(item.url);
        if (!labels.includes(label)) labels.push(label);
        const disk = isNetdisk(classifyLink(item.url));
        if (disk) indexes.push(i);
        diskLabels.push(label);
        codes.push(disk ? item.code : '');
      }
      this.inputCount = items.length;
      this.inputTags = labels;
      this.diskIndexes = indexes;
      this.diskLabels = diskLabels;
      this.detectedCodes = codes;
      this.extractCodes = codes.slice();
    } catch (_) {}
  }

  private canConsumeShare(): boolean {
    return this.pageVisible && this.ready && !!this.service && !this.busy && !this.loginOpen &&
      !this.updateRequired && !this.updateChecking && !this.automaticUpdateChecking &&
      (!this.activeModal || this.activeModal === 'clip') && !this.modalQueue.length;
  }

  private async consumeShare(): Promise<void> {
    if (!hasIncomingShare() || this.readingShare || !this.canConsumeShare()) return;
    this.readingShare = true;
    try {
      await this.refreshFeatures();
      if (!this.canConsumeShare()) return;
      const item = takeIncomingShare();
      if (!item) return;
      if (this.clipOpen) this.closeModal('clip');
      if (item.error) {
        this.setNotice(item.error, true);
        return;
      }
      this.selectTab(0);
      this.pastedTextPending = false;
      resetLastPrompted(item.text);
      this.inputChanged(item.text);
      await this.preview(true);
    } finally {
      this.readingShare = false;
    }
  }

  private chooseCloud(tree: CloudTree, entries: CloudNode[], label: string): Promise<CloudNode[]> {
    this.cloudTree = tree;
    this.cloudStack = [tree.root];
    this.cloudChosen = [];
    this.cloudPage = 0;
    this.cloudRows = entries;
    this.cloudHint = '';
    this.cloudLoading = false;
    this.cloudLabel = label;
    return new Promise<CloudNode[]>((resolve: (rows: CloudNode[]) => void) => {
      this.cloudFinish = resolve;
    });
  }

  private closeCloud(confirm: boolean): void {
    const finish = this.cloudFinish;
    this.cloudFinish = undefined;
    this.cloudTree = undefined;
    this.cloudLabel = '';
    this.cloudRows = [];
    this.cloudStack = [];
    if (finish) finish(confirm ? this.cloudChosen.slice() : []);
    this.cloudChosen = [];
  }

  private async browseCloud(stack: CloudNode[]): Promise<void> {
    const tree = this.cloudTree;
    if (!tree || this.cloudLoading) return;
    this.cloudLoading = true;
    this.cloudHint = '';
    try {
      const rows = await tree.list(stack[stack.length - 1]);
      if (tree !== this.cloudTree) return;
      this.cloudStack = stack;
      this.cloudPage = 0;
      this.cloudRows = rows;
    } catch (error) {
      if (tree !== this.cloudTree) return;
      const message = (error as Error).message || '';
      if (error instanceof FeatureUnavailableError) {
        this.cloudHint = error.message;
        return;
      }
      this.cloudHint = /登录|授权|会话/.test(message) ? '授权可能已失效，请取消后重新授权' : '目录读取失败，请重试或重新解析分享';
    } finally {
      if (tree === this.cloudTree) this.cloudLoading = false;
    }
  }

  onBackPress(): boolean {
    if (!this.cloudLabel || this.activeModal || this.updateRequired) return false;
    if (this.cloudLoading) return true;
    if (this.cloudStack.length <= 1) this.closeCloud(false);
    else this.browseCloud(this.cloudStack.slice(0, -1));
    return true;
  }

  private toggleCloud(rows: CloudNode[], checked: boolean): void {
    const ids = new Set<string>(rows.map((row: CloudNode) => row.fileId));
    const next = this.cloudChosen.filter((row: CloudNode) => !ids.has(row.fileId) &&
      (!checked || !row.ancestors.some((id: string) => ids.has(id))));
    this.cloudChosen = checked ? next.concat(rows) : next;
  }

  private cloudCovered(): boolean {
    return this.cloudStack.some((dir: CloudNode) => this.cloudChosen.some((row: CloudNode) => row.fileId === dir.fileId));
  }

  private cloudChecked(row: CloudNode): boolean {
    return this.cloudCovered() || this.cloudChosen.some((item: CloudNode) => item.fileId === row.fileId);
  }

  private cloudAll(): boolean {
    const ids = new Set<string>(this.cloudChosen.map((row: CloudNode) => row.fileId));
    return this.cloudRows.length > 0 && this.cloudRows.every((row: CloudNode) => ids.has(row.fileId));
  }

  private async preview(autoDownload: boolean = false): Promise<void> {
    if (!this.pageVisible || !this.service || !this.ready || this.busy) return;
    if (!this.input.trim()) {
      this.setNotice('请先粘贴分享文案或下载链接', true);
      return;
    }
    if (this.promptMissingAccount()) {
      this.resumeShareDownload = autoDownload;
      return;
    }
    this.busy = true;
    this.notice = '';
    this.previewOpen = false;
    const submitted = this.input;
    const codes = this.extractCodes.slice();
    const changed = (): boolean => {
      if (this.input === submitted && codes.length === this.extractCodes.length &&
        codes.every((code: string, index: number) => code === this.extractCodes[index])) return false;
      this.setNotice('链接或提取码已更改，请重新解析', true);
      return true;
    };
    const parsingAccount = getHuaweiAccount().unionId;
    let checkingFiles = false;
    try {
      const generation = this.cloudGeneration;
      const canceled = (): boolean => generation !== this.cloudGeneration || this.updateRequired || changed();
      const parsed = await resolveInputBatch(submitted, codes,
        (tree: CloudTree, rows: CloudNode[], label: string): Promise<CloudNode[]> => {
          // Mixed inputs still need a preview before unrelated links are queued.
          if (this.inputCount === 1) autoDownload = true;
          return this.chooseCloud(tree, rows, label);
        }, canceled);
      if (generation !== this.cloudGeneration || this.updateRequired) return;
      if (changed()) return;
      if (!parsed.length) throw new Error('链接未返回可下载的文件，请检查链接或授权状态');
      checkingFiles = true;
      const p = await this.service.preview(parsed);
      if (changed()) return;
      this.specs = parsed;
      if (parsingAccount && getHuaweiAccount().unionId === parsingAccount) reportSuccessfulParse(parsingAccount);
      if (autoDownload && !this.updateRequired && p.candidates.length && !p.conflicts.length) {
        await this.enqueueSelected(p.candidates);
        return;
      }
      this.previewScanned = p.scanned;
      this.previewReady = p.candidates.length;
      this.previewRenamed = p.renamed;
      this.previewConflicts = p.conflicts.length;
      this.previewItems = p.candidates.slice();
      this.selectedPaths = p.candidates.map((s: TransferSpec) => s.path);
      const folders: string[] = [];
      for (const s of p.candidates) {
        const dir = this.specDir(s.path);
        if (dir === '根目录') {
          if (!folders.includes(dir)) folders.push(dir);
        } else {
          const segs = dir.split('/');
          let acc = '';
          for (const seg of segs) {
            if (!seg) continue;
            acc = acc ? (acc + '/' + seg) : seg;
            if (!folders.includes(acc)) folders.push(acc);
          }
        }
      }
      this.previewFolders = folders;
      this.previewActiveFolder = '';
      this.previewQuery = '';
      this.previewPage = 0;
      animateTo({ duration: T.motion, curve: Curve.EaseOut }, () => {
        this.previewOpen = true;
      });
      if (!autoDownload && shouldPromptClipboardAfterResolve()) {
        this.enqueueModal('clipPerm');
      }
      if (!this.autoSaveAlbumOn && !this.albumPrompted &&
        p.candidates.some((s: TransferSpec) => isLikelyAlbumMediaPath(s.path))) {
        this.enqueueModal('albumPerm');
      }
    } catch (e) {
      if (e instanceof CloudCanceled || changed()) return;
      if (e instanceof PlatformAuthError) {
        const account = findAccountOption(e.key);
        if (account) {
          this.promptPlatformAuthorization(account);
          this.resumeShareDownload = autoDownload;
          return;
        }
      }
      if (!(e instanceof FeatureUnavailableError)) {
        appLog.report(checkingFiles ? Issue.Preflight : Issue.Resolve, e as Object);
      }
      this.setNotice((e as Error).message || '无法解析输入', true);
    } finally {
      this.busy = false;
    }
  }

  private promptMissingAccount(): boolean {
    if (!this.ready || this.busy || this.loginOpen || featureDisabled('download')) return false;
    if (this.authPromptOpen || this.modalQueue.includes('authPrompt')) return true;
    try {
      for (const entry of parseInputs(this.input)) {
        const key = promptBeforeParse(entry.url);
        if (!key || featureDisabled(key) || (key === 'bilibili' && this.guestBiliInput === this.input)) continue;
        const opt = findAccountOption(key);
        if (opt && !isCookieComplete(opt, getAccountCookie(key))) {
          this.promptPlatformAuthorization(opt, key === 'bilibili');
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  private promptPlatformAuthorization(opt: AccountOption, optional: boolean = false): void {
    this.resumeShareDownload = false;
    this.optionalBiliLogin = optional;
    this.resumeAuthInput = this.input;
    this.authTargetKey = opt.key;
    this.authTargetLabel = opt.label;
    this.enqueueModal('authPrompt');
  }

  private confirmPlatformAuthorization(): void {
    const opt = findAccountOption(this.authTargetKey);
    this.closeModal('authPrompt');
    if (opt && this.input === this.resumeAuthInput) this.openPlatformLogin(opt);
  }

  private specDir(path: string): string {
    const idx = path.lastIndexOf('/');
    if (idx <= 0) return '根目录';
    return path.substring(0, idx);
  }

  private specBaseName(path: string): string {
    const idx = path.lastIndexOf('/');
    if (idx < 0 || idx >= path.length - 1) return path;
    return path.substring(idx + 1);
  }

  private filteredPreviewItems(): TransferSpec[] {
    const q = this.previewQuery.trim().toLowerCase();
    return this.previewItems.filter((s: TransferSpec) => {
      if (this.previewActiveFolder) {
        const dir = this.specDir(s.path);
        if (this.previewActiveFolder === '根目录') {
          if (dir !== '根目录') return false;
        } else if (dir !== this.previewActiveFolder && !dir.startsWith(this.previewActiveFolder + '/')) {
          return false;
        }
      }
      if (q && !s.path.toLowerCase().includes(q)) return false;
      return true;
    });
  }

  private isPreviewSelected(path: string): boolean {
    return this.selectedPaths.includes(path);
  }

  private togglePreviewItem(path: string): void {
    const idx = this.selectedPaths.indexOf(path);
    if (idx >= 0) {
      const next = this.selectedPaths.slice();
      next.splice(idx, 1);
      this.selectedPaths = next;
    } else {
      const next = this.selectedPaths.slice();
      next.push(path);
      this.selectedPaths = next;
    }
  }

  private selectVisiblePreview(selectAll: boolean): void {
    const visible = this.filteredPreviewItems();
    const visibleIds = new Set<string>(visible.map((s: TransferSpec) => s.path));
    if (selectAll) {
      const next = this.selectedPaths.slice();
      visibleIds.forEach((id: string) => {
        if (!next.includes(id)) next.push(id);
      });
      this.selectedPaths = next;
    } else {
      this.selectedPaths = this.selectedPaths.filter((id: string) => !visibleIds.has(id));
    }
  }

  private invertVisiblePreview(): void {
    const visible = this.filteredPreviewItems();
    const next = this.selectedPaths.slice();
    for (const s of visible) {
      const idx = next.indexOf(s.path);
      if (idx >= 0) next.splice(idx, 1);
      else next.push(s.path);
    }
    this.selectedPaths = next;
  }

  private selectedPreviewBytes(): number {
    let total = 0;
    const selected = new Set<string>(this.selectedPaths);
    for (const s of this.previewItems) {
      if (s.size > 0 && selected.has(s.path)) total += s.size;
    }
    return total;
  }

  private async confirm(): Promise<void> {
    if (!this.service || this.busy || !this.previewOpen) return;
    const selected = new Set<string>(this.selectedPaths);
    const chosen = this.previewItems.filter((s: TransferSpec) => selected.has(s.path));
    if (chosen.length === 0) {
      this.setNotice('请至少勾选 1 个需要下载的文件', true);
      return;
    }
    await this.enqueueSelected(chosen);
  }

  private async enqueueSelected(chosen: TransferSpec[]): Promise<void> {
    if (!this.service || this.updateRequired) return;
    this.busy = true;
    try {
      const p: RecoveryPlan = await this.service.enqueue(chosen);
      resetLastPrompted(this.input.trim());
      this.previewOpen = false;
      this.previewItems = [];
      this.previewFolders = [];
      this.previewActiveFolder = '';
      this.previewQuery = '';
      this.previewPage = 0;
      this.selectedPaths = [];
      this.input = '';
      this.inputCount = 0;
      this.inputTags = [];
      this.clearShareCodes();
      this.setNotice(`已加入下载队列：${p.candidates.length} 个文件`, false);
      this.syncLocalLists();
      animateTo({ duration: T.motion, curve: Curve.EaseOut }, () => {
        this.tab = 1;
        this.batch = '';
        this.filter = 0;
        this.page = 0;
      });
    } catch (e) {
      if (!(e instanceof FeatureUnavailableError)) appLog.report(Issue.Queue, e as Object);
      this.setNotice((e as Error).message || '入队失败', true);
    } finally {
      this.busy = false;
    }
  }

  private async toggle(id: string): Promise<void> {
    if (!this.service || this.busy) return;
    this.busy = true;
    try {
      await this.service.toggle(id);
      this.syncLocalLists();
    } catch (e) {
      appLog.report(Issue.Control, e as Object);
      this.setNotice('操作未完成，请检查任务状态', true);
    } finally {
      this.busy = false;
    }
  }

  private async retry(id: string): Promise<void> {
    if (!this.service || this.busy) return;
    this.busy = true;
    try {
      await this.service.retry(id);
      this.syncLocalLists();
    } catch (e) {
      if (e instanceof PlatformAuthError) {
        const opt = findAccountOption(e.key);
        if (opt) { this.openPlatformLogin(opt); return; }
      }
      if (!(e instanceof FeatureUnavailableError)) appLog.report(Issue.Control, e as Object);
      this.setNotice((e as Error).message || '无法重试，请检查任务状态', true);
    } finally {
      this.busy = false;
    }
  }

  private async exportFile(id: string): Promise<void> {
    if (!this.service || this.busy) return;
    this.busy = true;
    try {
      if (await this.service.export(id)) this.setNotice('已另存到所选位置', false);
    } catch (e) {
      appLog.report(Issue.Export, e as Object);
      this.setNotice((e as Error).message || '导出失败，请重新选择保存位置', true);
    } finally {
      this.busy = false;
    }
  }

  private async removeDownloadTask(id: string): Promise<void> {
    if (!this.service || this.busy) return;
    this.busy = true;
    try {
      await this.service.removeTask(id);
      if (this.peekId === id) this.peekId = '';
      this.syncLocalLists();
      this.setNotice('已从下载列表移除该任务', false);
    } catch (e) {
      appLog.report(Issue.Remove, e as Object);
      this.setNotice((e as Error).message || '移除任务失败', true);
    } finally {
      this.busy = false;
    }
  }

  private async deleteFile(id: string): Promise<void> {
    if (!this.service || this.busy) return;
    this.busy = true;
    try {
      await this.service.deleteCompleted(id);
      this.confirmDeleteId = '';
      this.syncLocalLists();
      this.setNotice('已删除本地文件（已保留到下载历史）', false);
      this.scheduleAutoSync(800, true);
    } catch (e) {
      appLog.report(Issue.Files, e as Object);
      this.setNotice((e as Error).message || '删除文件失败', true);
    } finally {
      this.busy = false;
    }
  }

  private async removeHistoryRow(id: string): Promise<void> {
    if (!this.service || this.busy) return;
    this.busy = true;
    try {
      await this.service.removeHistory(id);
      this.syncLocalLists();
    } catch (e) {
      appLog.report(Issue.History, e as Object);
      this.setNotice('删除历史记录失败', true);
    } finally {
      this.busy = false;
    }
  }

  private async clearAllHistory(): Promise<void> {
    if (!this.service || this.busy) return;
    this.busy = true;
    try {
      await this.service.clearHistory();
      this.syncLocalLists();
      this.setNotice('已清空下载历史', false);
    } catch (e) {
      appLog.report(Issue.History, e as Object);
      this.setNotice('清空历史失败', true);
    } finally {
      this.busy = false;
    }
  }

  private async requestDownloadDir(): Promise<void> {
    if (!this.service || this.busy) return;
    this.busy = true;
    try {
      const ok = await this.service.authorizeSystemDownloads();
      this.systemDirReady = this.service.isSystemStorage();
      this.storagePath = this.service.storageLabel();
      this.setNotice(ok ? '已启用系统下载目录（Download/FlowGet）' : '未获得系统下载目录授权，继续使用应用沙箱', !ok);
    } catch (e) {
      appLog.report(Issue.Files, e as Object);
    } finally {
      this.busy = false;
    }
  }

  private requestHuaweiLogin(): void {
    if (!this.hostContext || this.busy) return;
    this.enqueueModal('hwLogin');
  }

  private async loginHuawei(): Promise<void> {
    if (!this.hostContext || this.busy) return;
    this.closeModal('hwLogin');
    this.busy = true;
    try {
      const profile = await signInHuawei(this.hostContext);
      reportActiveUser(profile.unionId);
      this.refreshHuaweiState();
      const displayName = profile.nickName || maskedHuaweiId();
      if (this.service) {
        const report = await this.service.syncHistoryWithAccount(profile.unionId);
        this.syncLocalLists();
        this.accountVersion++;
        this.refreshAuthorizedAccounts();
        this.refreshHuaweiState();
        if (report.cloudSynced) {
          this.setNotice(`华为账号已登录（${displayName}），已从云端同步 ${report.total} 条记录`, false);
        } else {
          this.setNotice(`华为账号已登录（${displayName}），已保留 ${report.total} 条本地记录`, false);
        }
      } else {
        this.setNotice(profile.profileAuthorized ? `华为账号已登录（${displayName}）` : '华为账号登录成功', false);
      }
    } catch (e) {
      if ((e as Error).message !== '已取消华为账号授权登录') appLog.report(Issue.Login, e as Object);
      this.setNotice((e as Error).message || '华为账号登录失败', true);
    } finally {
      this.busy = false;
    }
  }

  private async syncNow(): Promise<void> {
    if (featureDisabled('cloud-sync')) {
      this.setNotice('云同步暂不可用，请稍后重试', true);
      return;
    }
    if (!this.service || this.busy) return;
    const uid = getHuaweiAccount().unionId;
    if (!uid) { this.setNotice('请先登录华为账号', true); return; }
    this.busy = true;
    try {
      const report = await this.service.syncHistoryWithAccount(uid);
      this.syncLocalLists();
      this.accountVersion++;
      this.refreshAuthorizedAccounts();
      this.refreshHuaweiState();
      if (report.cloudSynced) {
        this.setNotice(`华为云同步完成（共 ${report.total} 条，上传 ${report.uploaded} / 拉取 ${report.downloaded}）`, false);
      } else {
        this.setNotice(`已保存 ${report.total} 条本地记录；${report.hint}`, false);
      }
    } catch (e) {
      appLog.report(Issue.Sync, e as Object);
      this.setNotice((e as Error).message || '同步失败', true);
    } finally {
      this.busy = false;
    }
  }

  private async updateThreads(count: number): Promise<void> {
    if (!this.service) return;
    await this.service.setMaxConcurrency(count);
    this.maxThreads = this.service.getMaxConcurrency();
    this.setNotice(count <= 1 ? '已设为单连接下载（不启用分片）' : `已将分片并发引擎设为 ${this.maxThreads} 线程`, false);
  }

  private async toggleLiveProgress(): Promise<void> {
    if (!this.service) return;
    const next = !this.liveOn;
    await this.service.setLiveProgressEnabled(next);
    this.liveOn = this.service.liveProgressEnabled();
    this.liveLabel = this.service.liveProgressStatus();
    this.setNotice(next ? '已开启下载进度与完成通知' : '已关闭下载进度与完成通知', false);
  }

  private async testNotify(): Promise<void> {
    if (!this.service) return;
    const msg = await this.service.testCompletionNotification();
    this.liveLabel = this.service.liveProgressStatus();
    this.setNotice(msg, msg.includes('失败') || msg.includes('未开启') || msg.includes('拒绝'));
  }

  private async checkLiveView(): Promise<void> {
    if (!this.service) return;
    const message = await this.service.checkLiveView();
    this.setNotice(message, message.includes('失败') || message.includes('未开启') || message.includes('未认可'));
  }

  private async openNotifySettings(): Promise<void> {
    if (!this.service) return;
    const msg = await this.service.openNotificationSettings();
    this.setNotice(msg, msg.includes('无法打开'));
  }

  private async copyContact(value: string, label: string): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, value);
      await pasteboard.getSystemPasteboard().setData(data);
      this.setNotice(`已复制${label}：${value}`, false);
    } catch (e) {
      appLog.report(Issue.Clipboard, e as Object);
      this.setNotice(`复制失败，请手动记录${label}：${value}`, true);
    }
  }

  private async checkFirstLaunchQqModal(context: common.UIAbilityContext): Promise<void> {
    try {
      const pref = await preferences.getPreferences(context, 'flowget_onboarding');
      this.albumPrompted = await pref.get('album_prompted', false) === true;
      const shown = await pref.get('qq_group_welcome_shown', false);
      if (shown !== true) {
        this.enqueueModal('qqWelcome');
      }
    } catch (_) {}
  }

  private async markQqWelcomeShown(): Promise<void> {
    if (!this.hostContext) return;
    try {
      const pref = await preferences.getPreferences(this.hostContext, 'flowget_onboarding');
      await pref.put('qq_group_welcome_shown', true);
      await pref.flush();
    } catch (_) {}
  }

  private async copyQqWelcomeAndClose(): Promise<void> {
    await this.markQqWelcomeShown();
    this.closeModal('qqWelcome');
    await this.copyContact('1140143559', '官方交流 QQ 群');
  }

  private async dismissQqWelcome(): Promise<void> {
    await this.markQqWelcomeShown();
    this.closeModal('qqWelcome');
  }

  private async logoutHuawei(): Promise<void> {
    await signOutHuawei(this.hostContext);
    stopMetricsReporter();
    this.refreshHuaweiState();
    this.setNotice('已退出华为账号（本地下载历史已保留）', false);
  }

  private refreshUpdatePolicy(immediate: boolean = false): void {
    if (immediate || Date.now() - this.lastUpdateCheckAt >= 300000) this.checkAppUpdate(false);
  }

  private applyUpdate(result: UpdateCheckResult): void {
    this.updateLatestName = result.latestName;
    this.updateNotes = result.notes;
    this.updateUrl = result.downloadUrl || DEFAULT_DOWNLOAD_PAGE;
    this.updateRequired = result.required;
  }

  private async checkAppUpdate(manual: boolean): Promise<void> {
    if (manual ? this.updateChecking : this.automaticUpdateChecking || this.updateChecking) return;
    if (manual) this.updateChecking = true;
    else this.automaticUpdateChecking = true;
    this.lastUpdateCheckAt = Date.now();
    try {
      const res = await checkForAppUpdate(manual);
      this.updateCheckHint = res.error;
      if (res.required) {
        this.applyUpdate(res);
        this.closeModal('update');
      } else if (res.hasUpdate && (manual || res.latestCode !== this.lastOfferedVersion)) {
        this.applyUpdate(res);
        this.lastOfferedVersion = res.latestCode;
        this.enqueueModal('update');
      } else if (manual) {
        if (res.error) {
          appLog.report(Issue.Update, res.error);
          this.setNotice(res.error, true);
        } else {
          this.setNotice('当前已是最新版本（' + this.displayVersion + '）', false);
        }
      }
    } catch (e) {
      if (manual) {
        appLog.report(Issue.Update, e as Object);
        this.setNotice('检查更新失败，请稍后重试', true);
      }
    } finally {
      if (manual) this.updateChecking = false;
      else this.automaticUpdateChecking = false;
    }
  }

  private async jumpToUpdatePage(): Promise<void> {
    const target = this.updateUrl || DEFAULT_DOWNLOAD_PAGE;
    this.closeModal('update');
    if (!this.hostContext) return;
    try {
      await openUpdateDownloadPage(this.hostContext, target);
    } catch (_) {
      if (this.updateRequired) {
        try {
          await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, target));
          this.updateCheckHint = '无法打开更新页，已复制地址，可在浏览器中打开。';
        } catch (_) {
          this.updateCheckHint = '无法打开更新页，请检查网络后重试。';
        }
      } else {
        await this.copyContact(target, '更新下载页链接');
      }
    }
  }

  private async snoozeUpdateModal(): Promise<void> {
    if (this.updateRequired) return;
    this.closeModal('update');
    try {
      await snoozeUpdateThreeDays();
      this.setNotice('已设置 3 天内不再自动提醒更新', false);
    } catch (_) {}
  }

  private jumpDownloads(filterIndex: number): void {
    this.tab = 1;
    this.batch = '';
    this.filter = filterIndex;
    this.page = 0;
  }

  private fileProgressValue(t: DownloadTask): number {
    if (t.status === TaskState.Completed) return 100;
    if (t.total > 0) return this.percent(t);
    if (this.shownBytes(t) > 0 && (t.status === TaskState.Running || t.status === TaskState.Paused)) {
      return Math.min(95, 12 + Math.floor(Math.log10(this.shownBytes(t) + 10) * 11));
    }
    return 0;
  }

  private fileProgressText(t: DownloadTask): string {
    const speedPart = t.status === TaskState.Running && t.speedBps > 0 ? ` · ${this.formatSpeed(t.speedBps)}` : '';
    if (t.status === TaskState.Completed) {
      return `100% · ${this.formatBytes(t.total >= 0 ? t.total : this.shownBytes(t))}`;
    }
    if (t.total > 0) {
      return `${this.percent(t)}% · ${this.formatReceived(t)} / ${this.formatBytes(t.total)}${speedPart}`;
    }
    if (this.shownBytes(t) > 0) {
      return `已下载 ${this.formatReceived(t)}${speedPart}`;
    }
    return (t.status === TaskState.Running ? '连接传输中…' : '等待获取大小') + speedPart;
  }

  private formatReceived(t: DownloadTask): string {
    const bytes = this.shownBytes(t);
    if (t.status !== TaskState.Running || bytes < 1048576) return this.formatBytes(bytes);
    if (bytes < 1073741824) return (bytes / 1048576).toFixed(2) + ' MB';
    return (bytes / 1073741824).toFixed(4) + ' GB';
  }

  private formatBytes(bytes: number): string {
    if (bytes < 0) return '大小未知';
    if (bytes < 1024) return bytes.toString() + ' B';
    if (bytes < 1048576) return (bytes / 1024).toFixed(1) + ' KB';
    if (bytes < 1073741824) return (bytes / 1048576).toFixed(1) + ' MB';
    return (bytes / 1073741824).toFixed(2) + ' GB';
  }

  private formatSpeed(bps: number): string {
    if (bps <= 0) return '0 B/s';
    if (bps < 1024) return bps.toString() + ' B/s';
    if (bps < 1048576) return (bps / 1024).toFixed(1) + ' KB/s';
    return (bps / 1048576).toFixed(1) + ' MB/s';
  }

  private formatTime(ms: number): string {
    if (!ms || ms <= 0) return '';
    const d = new Date(ms);
    const pad = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
    return pad(d.getMonth() + 1) + '-' + pad(d.getDate()) + ' ' + pad(d.getHours()) + ':' + pad(d.getMinutes());
  }

  private fileExt(path: string): string {
    const idx = path.lastIndexOf('.');
    if (idx < 0 || idx >= path.length - 1) return 'FILE';
    const ext = path.substring(idx + 1).toUpperCase();
    return ext.length <= 5 ? ext : 'FILE';
  }

  private displayState(t: DownloadTask): string {
    switch (t.status) {
      case TaskState.Pending: return '排队中';
      case TaskState.Preparing: return '准备中';
      case TaskState.Running: return '下载中';
      case TaskState.Waiting: return '等待网络';
      case TaskState.Paused: return '已暂停';
      case TaskState.Completed: return '已完成';
      case TaskState.Failed: return '失败';
      default: return '待确认';
    }
  }

  private stateColor(t: DownloadTask): string {
    const p = this.c();
    if (t.status === TaskState.Completed) return p.success;
    if (t.status === TaskState.Failed) return p.error;
    if (t.status === TaskState.Running || t.status === TaskState.Preparing) return p.accent;
    if (t.status === TaskState.Waiting || t.status === TaskState.Unknown) return p.warning;
    return p.muted;
  }

  private stateBg(t: DownloadTask): string {
    const p = this.c();
    if (t.status === TaskState.Completed) return p.successBg;
    if (t.status === TaskState.Failed) return p.errorBg;
    if (t.status === TaskState.Running || t.status === TaskState.Preparing) return p.progress;
    if (t.status === TaskState.Waiting || t.status === TaskState.Unknown) return p.warningBg;
    return p.surfaceAlt;
  }

  private percent(t: DownloadTask): number {
    return t.status === TaskState.Completed ? 100 : (t.total > 0 ? Math.max(0, Math.min(99, Math.floor(this.shownBytes(t) * 100 / t.total))) : 0);
  }

  private qualityKeys(): string[] {
    return ['highest', '1080p', '720p', '540p', '360p'];
  }

  private qualitySelectOptions(): SelectOption[] {
    return [
      { value: '最高清晰度（默认）' },
      { value: '1080P' },
      { value: '720P' },
      { value: '540P' },
      { value: '360P' }
    ];
  }

  private qualityIndex(): number {
    const idx = this.qualityKeys().indexOf(this.videoQuality);
    return idx >= 0 ? idx : 0;
  }

  private qualityLabel(code: string): string {
    switch (code) {
      case '1080p': return '1080P';
      case '720p': return '720P';
      case '540p': return '540P';
      case '360p': return '360P';
      default: return '最高清晰度（默认）';
    }
  }

  private async toggleAutoSaveAlbum(): Promise<void> {
    if (!this.service || this.busy) return;
    const next = !this.autoSaveAlbumOn;
    this.busy = true;
    try {
      const ok = await this.service.setAutoSaveToAlbum(next);
      this.autoSaveAlbumOn = this.service.autoSaveToAlbumEnabled();
      if (next && !ok) {
        this.setNotice('未获得系统相册写入权限，自动存入相册保持关闭（文件继续保留在下载目录）', true);
      } else if (next) {
        this.setNotice('已开启自动存入系统相册，图片与视频保存成功后将自动清理下载目录副本', false);
      } else {
        this.setNotice('已关闭自动存入系统相册', false);
      }
    } catch (e) {
      appLog.report(Issue.Save, e as Object);
      this.setNotice((e as Error).message || '切换相册保存设置失败', true);
    } finally {
      this.busy = false;
    }
  }

  private async updateVideoQuality(index: number): Promise<void> {
    if (!this.service) return;
    const keys = this.qualityKeys();
    const chosen = index >= 0 && index < keys.length ? keys[index] : 'highest';
    try {
      await this.service.setVideoQualityPreference(chosen);
      this.videoQuality = this.service.videoQualityPreference();
      this.setNotice(`已将视频清晰度偏好设为 ${this.qualityLabel(this.videoQuality)}`, false);
    } catch (e) {
      appLog.report(Issue.Save, e as Object);
      this.setNotice((e as Error).message || '保存清晰度设置失败', true);
    }
  }

  private async retryAlbumForTask(id: string): Promise<void> {
    if (!this.service || this.busy) return;
    this.busy = true;
    try {
      const ok = await this.service.retryAlbumSave(id);
      this.syncLocalLists();
      if (ok) {
        this.setNotice('正在重新存入系统相册…', false);
      } else {
        this.setNotice('未获得相册权限或本地文件不可用，原文件已保留', true);
      }
    } catch (e) {
      appLog.report(Issue.Save, e as Object);
      this.setNotice((e as Error).message || '存入相册失败，原文件已保留', true);
    } finally {
      this.busy = false;
    }
  }

  private isSavedOnlyInAlbum(t: DownloadTask): boolean {
    return t.status === TaskState.Completed && t.savedToAlbum && !t.albumCleanupPending;
  }

  private localFileCount(): number {
    let count = 0;
    for (const r of this.rows) {
      if (r.status === TaskState.Completed && !this.isSavedOnlyInAlbum(r)) count++;
    }
    return count;
  }

  private visible(): DownloadTask[] {
    const matches = this.rows.filter((t: DownloadTask) => this.tab === 2
      ? (t.status === TaskState.Completed && !this.isSavedOnlyInAlbum(t))
      : (this.batch === '' || t.batchId === this.batch) && (
        this.filter === 0
        || (this.filter === 1 && t.status !== TaskState.Completed && t.status !== TaskState.Failed)
        || (this.filter === 2 && t.status === TaskState.Completed)
        || (this.filter === 3 && t.status === TaskState.Failed)
      ));
    // 任务按创建时间升序加载，新任务追加到末尾。只反转筛选副本，分页前让最新任务排在首位。
    return this.tab === 1 ? matches.reverse() : matches;
  }

  private recentTasks(): DownloadTask[] {
    return this.rows.slice().sort((a: DownloadTask, b: DownloadTask) => b.updatedAt - a.updatedAt).slice(0, 3);
  }

  private completedBytes(): number {
    let total = 0;
    for (const r of this.rows) {
      if (r.status === TaskState.Completed && !this.isSavedOnlyInAlbum(r) && r.total > 0) total += r.total;
    }
    return total;
  }

  private tabContentTransition(): TransitionEffect {
    return TransitionEffect.asymmetric(
      TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 12 })).animation({ duration: 220, curve: Curve.EaseOut }),
      TransitionEffect.OPACITY.animation({ duration: 120, curve: Curve.EaseIn })
    );
  }

  private blurOptions(): BackgroundBlurStyleOptions {
    return {
      colorMode: this.darkMode ? ThemeColorMode.DARK : ThemeColorMode.LIGHT,
      adaptiveColor: AdaptiveColor.DEFAULT
    };
  }

  private sideItems(): HdsSideMenuMainItem[] {
    return this.labels.map((label: string, index: number) => new HdsSideMenuMainItem({
      itemId: 'nav-' + index.toString(), label: label,
      symbol: new SymbolGlyphModifier(this.dockIcons[index])
    }));
  }

  @Builder navItem(label: string, index: number) {
    Button({ type: ButtonType.Normal }) {
      Flex({
        direction: this.wide ? FlexDirection.Row : FlexDirection.Column,
        alignItems: ItemAlign.Center,
        justifyContent: this.wide ? FlexAlign.Start : FlexAlign.Center
      }) {
        if (this.wide) {
          Row().width(3).height(18).borderRadius(2).margin({ right: 10 })
            .backgroundColor(this.tab === index ? this.c().accent : Color.Transparent);
        }
        Text(label)
          .fontSize(this.wide ? 15 : 13)
          .minFontSize(10)
          .maxFontSize(this.wide ? 15 : 13)
          .fontWeight(this.tab === index ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.tab === index ? this.c().accentInk : this.c().controlMuted)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis });
        if (!this.wide) {
          Row().width(this.tab === index ? 18 : 0).height(3).borderRadius(2).margin({ top: 4 })
            .backgroundColor(this.c().accent);
        }
      }
      .width('100%').height('100%')
    }
    .accessibilityText(label)
    .accessibilitySelected(this.tab === index)
    .attributeModifier(new ControlSurface(this.tab === index ? this.c().navFill : this.c().surface, this.c()))
    .width(this.wide ? '100%' : 'auto')
    .layoutWeight(this.wide ? 0 : 1)
    .height(T.touchMin)
    .padding({ left: this.wide ? 12 : 0, right: this.wide ? 12 : 0, top: 0, bottom: 0 })
    .borderRadius(this.wide ? T.radiusSm : T.radiusMd)
    .focusOnTouch(false)
    .onClick(() => { this.selectTab(index); });
  }

  private selectTab(index: number): void {
    this.tab = index;
    this.page = 0;
    this.batch = '';
  }

  private dockBottom(): number {
    return Math.max(12, this.safeBottom() + 6);
  }

  private contentPadding(): Padding {
    const gap = this.wide ? T.padding : 16;
    return { top: gap, left: gap, right: gap, bottom: gap + (this.portrait ? this.dockHeight + this.dockBottom() : 0) };
  }

  private dockItem(label: string, index: number): BottomTabBarStyle {
    const normal = new SymbolGlyphModifier(this.dockIcons[index]);
    normal.fontSize(24).fontColor([this.c().dockInk]);
    const selected = new SymbolGlyphModifier(this.dockIcons[index]);
    selected.fontSize(24).fontColor([this.c().dockSelected]).fontWeight(FontWeight.Medium);
    const symbols: TabBarSymbol = { normal: normal, selected: selected };
    return BottomTabBarStyle.of(symbols, label)
      .layoutMode(LayoutMode.VERTICAL)
      .labelStyle({
        font: { size: 11, weight: FontWeight.Medium },
        selectedColor: this.c().dockSelected,
        unselectedColor: this.c().dockInk
      });
  }

  @Builder portraitTabs() {
    if (deviceInfo.sdkApiVersion >= 23) {
      HdsTabs({ barPosition: BarPosition.End, index: this.tab }) {
        ForEach(this.labels, (label: string, index: number) => {
          TabContent() {
            if (this.tab === index) {
              this.body();
            }
          }.tabBar(this.dockItem(label, index))
        }, (label: string) => label)
      }
      .width('100%').height('100%')
      .scrollable(false)
      .animationDuration(0)
      .barMode(BarMode.Fixed)
      .barHeight(this.dockHeight)
      .barOverlap(true)
      .divider({ mode: DividerMode.NONE })
      .barFloatingStyle({
        barWidth: { mediumWidth: 420, largeWidth: 440 },
        barSideMargin: 16,
        barBottomMargin: this.dockBottom(),
        lightColor: this.c().dockLight,
        systemMaterialEffect: {
          materialType: hdsMaterial.MaterialType.IMMERSIVE,
          materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE
        },
        thermoCtrl: true
      })
      .onTabBarClick((index: number) => { this.selectTab(index); })
      .onChange((index: number) => { if (this.tab !== index) this.selectTab(index); })
    } else {
      this.legacyPortraitTabs();
    }
  }

  // API 20–22 没有 HDS 悬浮栏，以同一组系统图标和原生模糊保留竖屏入口。
  @Builder legacyPortraitTabs() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column() { this.body(); }.width('100%').height('100%')
      Row() {
        ForEach(this.labels, (label: string, index: number) => {
          Button({ type: ButtonType.Normal }) {
            Column({ space: 3 }) {
              SymbolGlyph(this.dockIcons[index]).fontSize(24)
                .fontColor([this.tab === index ? this.c().dockSelected : this.c().dockInk])
              Text(label).fontSize(11).fontWeight(FontWeight.Medium).maxLines(1)
                .fontColor(this.tab === index ? this.c().dockSelected : this.c().dockInk)
            }
          }
          .layoutWeight(1).height('100%').padding(0)
          .backgroundColor(Color.Transparent).borderRadius(28)
          .accessibilityText(label).accessibilitySelected(this.tab === index)
          .onClick(() => { this.selectTab(index); })
        }, (label: string) => label)
      }
      .width('92%').constraintSize({ maxWidth: 440 }).height(this.dockHeight)
      .padding({ left: 8, right: 8 }).margin({ bottom: this.dockBottom() })
      .backgroundBlurStyle(BlurStyle.COMPONENT_THICK, this.blurOptions())
      .border({ width: 1, color: this.c().cardBorder }).borderRadius(this.dockHeight / 2)
      .shadow({ radius: 16, color: this.c().cardShadow, offsetY: 4 })
    }.width('100%').height('100%')
  }

  @Builder nav() {
    if (this.wide) {
      Column({ space: 8 }) {
        if (!this.shortWindow) {
          Column({ space: 4 }) {
            Text('FlowGet').fontSize(22).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
            Text(this.displayVersion).fontSize(11).fontColor(this.c().accentInk)
              .padding({ left: 8, right: 8, top: 2, bottom: 2 })
              .backgroundColor(this.c().progress).borderRadius(999);
          }.alignItems(HorizontalAlign.Start).width('100%').padding({ left: 12, top: 12, bottom: 16 })
            .borderRadius(T.radiusSm)
            .visualEffect(
              new hdsEffect.HdsEffectBuilder()
                .pointLight({ illuminatedType: hdsEffect.PointLightIlluminatedType.BORDER })
                .buildEffect()
            );
        }

        if (canIUse('SystemCapability.UIDesign.HDSPattern.Standard')) {
          HdsSideMenu({
            items: this.sideItems(), selectedIndex: this.tab, maxItemTextLines: 1,
            $selectedIndex: (index: number) => { this.selectTab(index); }
          }).width('100%').layoutWeight(1)
        } else {
          ForEach(this.labels, (label: string, index: number) => {
            this.navItem(label, index);
          }, (label: string) => label)
          Blank()
        }
        if (!this.shortWindow) {
          Text(this.stats.active > 0 ? (this.totalSpeed > 0 ? `↓ ${this.formatSpeed(this.totalSpeed)}` : `${this.stats.active} 个下载中`) : '空闲')
            .fontSize(12).fontColor(this.stats.active > 0 ? this.c().accent : this.c().muted).padding({ left: 12, bottom: 12 });
        }
      }.alignItems(HorizontalAlign.Start)
        .padding({ left: 12, right: 12, top: 12 + this.safeTop(), bottom: 12 + this.safeBottom() })
        .attributeModifier(new PanelSurface(this.c())).width(176).height('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    } else {
      Row({ space: 4 }) {
        ForEach(this.labels, (label: string, index: number) => {
          this.navItem(label, index);
        }, (label: string) => label)
      }.padding({ left: 10, right: 10, top: 8, bottom: 8 + this.safeBottom() })
        .attributeModifier(new PanelSurface(this.c())).width('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    }
  }

  @Builder statCard(label: string, value: number, accentColor: string, filterIndex: number) {
    Column({ space: 6 }) {
      Text(value.toString()).fontSize(32).fontWeight(FontWeight.Bold).fontColor(value > 0 ? accentColor : this.c().ink);
      Text(label).fontSize(13).fontColor(this.c().muted);
    }.alignItems(HorizontalAlign.Start).padding(20).borderRadius(T.radius).attributeModifier(new PanelSurface(this.c()))
      .hoverEffect(HoverEffect.Highlight)
      .layoutWeight(1)
      .onClick(() => { this.jumpDownloads(filterIndex); })
  }

  @Builder home() {
    Scroll() {
      Column({ space: T.gap }) {
        Row({ space: 8 }) {
          Text('FlowGet').fontSize(32).minFontSize(22).maxFontSize(32).maxLines(1)
            .fontWeight(FontWeight.Bold).fontColor(this.c().ink);
          Text(this.displayVersion).fontSize(12).minFontSize(10).maxFontSize(12).maxLines(1)
            .fontWeight(FontWeight.Medium).fontColor(this.c().accentInk)
            .padding({ left: 9, right: 9, top: 4, bottom: 4 })
            .backgroundColor(this.c().progress).borderRadius(999);
          Blank()
          if (this.totalSpeed > 0) {
            Text(`↓ ${this.formatSpeed(this.totalSpeed)}`)
              .fontSize(12).minFontSize(10).maxFontSize(12).maxLines(1)
              .fontWeight(FontWeight.Medium).fontColor(this.c().accentInk)
              .padding({ left: 9, right: 9, top: 4, bottom: 4 })
              .backgroundColor(this.c().progress).borderRadius(999);
          } else {
            Text(this.systemDirReady ? '系统下载目录' : '应用沙箱')
              .fontSize(12).minFontSize(10).maxFontSize(12).maxLines(1)
              .fontColor(this.systemDirReady ? this.c().success : this.c().warning)
              .padding({ left: 9, right: 9, top: 4, bottom: 4 })
              .backgroundColor(this.systemDirReady ? this.c().successBg : this.c().warningBg).borderRadius(999);
          }
        }.width('100%').alignItems(VerticalAlign.Center);

        Column({ space: 12 }) {
          Row({ space: 10 }) {
            Text('新建下载').fontSize(20).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
            Blank()
            Button('粘贴并识别', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(36).fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.c().accent)
              .padding({ left: 8, right: 6, top: 4, bottom: 4 })
              .onClick(() => { this.pasteFromClipboard(); });
            if (this.input.length > 0) {
              Button('清空', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(32).fontSize(13).fontColor(this.c().muted).padding({ left: 6, right: 4, top: 4, bottom: 4 })
                .onClick(() => { this.inputChanged(''); this.notice = ''; });
            }
          }.width('100%').margin({ top: 2 });

          TextArea({ placeholder: '粘贴分享文案或下载链接…', text: this.input })
            .height(112).borderRadius(T.radiusSm)
            .fontSize(14).fontColor(this.c().ink).placeholderColor(this.c().muted)
            .attributeModifier(new PanelSurface(this.c(), true, this.inputFocused))
            .onFocus(() => { this.inputFocused = true; })
            .onBlur(() => { this.inputFocused = false; })
            .onPaste(() => { this.pastedTextPending = true; })
            .onChange((value: string) => {
              this.inputChanged(value);
              if (this.pastedTextPending) {
                this.pastedTextPending = false;
                this.promptMissingAccount();
              }
            });

          Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
            Text(this.inputCount > 0 ? `已识别 ${this.inputCount} 个链接` : '等待粘贴链接')
              .fontSize(12).fontWeight(FontWeight.Medium).maxLines(1)
              .fontColor(this.inputCount > 0 ? this.c().accent : this.c().muted)
              .margin({ right: 8, bottom: 4 });
            ForEach(this.inputTags, (tag: string) => {
              Text(tag).fontSize(11).fontColor(this.c().accentInk).maxLines(1)
                .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                .backgroundColor(this.c().progress).borderRadius(999)
                .margin({ right: 6, bottom: 4 });
            }, (tag: string) => tag)
          }.width('100%');

          if (this.diskIndexes.length > 0) {
            Column({ space: 8 }) {
              ForEach(this.diskIndexes.slice(this.diskPage * 3, this.diskPage * 3 + 3), (idx: number) => {
                Row({ space: 8 }) {
                  Text((this.inputCount > 1 ? (idx + 1).toString() + ' · ' : '') + this.diskLabels[idx] + '提取码')
                    .fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.c().ink)
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '46%' });
                  TextInput({ placeholder: '选填', text: this.extractCodes[idx] })
                    .layoutWeight(1).height(38).fontSize(13).fontColor(this.c().ink)
                    .placeholderColor(this.c().muted)
                    .borderRadius(8).attributeModifier(new PanelSurface(this.c(), true)).maxLength(32)
                    .onChange((v: string) => {
                      if (this.extractCodes[idx] === v) return;
                      this.extractCodes[idx] = v;
                      this.previewOpen = false;
                    });
                  if (this.extractCodes[idx] && this.extractCodes[idx] === this.detectedCodes[idx]) {
                    Text('自动识别').fontSize(11).fontColor(this.c().success);
                  }
                }.width('100%').alignItems(VerticalAlign.Center);
              }, (idx: number) => idx.toString())
              if (this.diskIndexes.length > 3) {
                Row({ space: 12 }) {
                  Button('上一页').height(30).fontSize(12).enabled(this.diskPage > 0).attributeModifier(new ControlSurface(this.c().primaryBtn, this.c())).fontColor(this.c().primaryBtnInk)
                    .onClick(() => { this.diskPage--; });
                  Text((this.diskPage + 1).toString() + ' / ' + Math.ceil(this.diskIndexes.length / 3).toString())
                    .fontSize(12).fontColor(this.c().muted);
                  Button('下一页').height(30).fontSize(12).enabled((this.diskPage + 1) * 3 < this.diskIndexes.length).attributeModifier(new ControlSurface(this.c().primaryBtn, this.c())).fontColor(this.c().primaryBtnInk)
                    .onClick(() => { this.diskPage++; });
                }
              }
            }.width('100%').padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .backgroundColor(this.c().surfaceAlt).borderRadius(T.radiusSm)
              .border({ width: 1, color: this.c().cardBorder });
          }

          LiquidButton({
            label: this.busy ? '正在解析…' : '解析并检查',
            bgColor: this.c().primaryBtn,
            fgColor: this.c().primaryBtnInk,
            rimColor: this.c().cardBorder,
            shadowColor: this.c().cardShadow,
            primary: true,
            alwaysGlow: true,
            loading: this.busy,
            disabled: !this.ready || this.busy,
            btnHeight: T.touchMin,
            btnRadius: T.radiusSm,
            fontSize: 15,
            btnWidth: this.wide ? 208 : '100%',
            onTap: () => { this.preview(); }
          });

          if (this.previewOpen) {
            Column({ space: 12 }) {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text(this.previewReady.toString()).fontSize(20).fontWeight(FontWeight.Bold).fontColor(this.c().accent);
                  Text('待下载').fontSize(11).fontColor(this.c().muted);
                }.layoutWeight(1).alignItems(HorizontalAlign.Center);
                Column({ space: 2 }) {
                  Text(this.previewScanned.toString()).fontSize(20).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
                  Text('解析总数').fontSize(11).fontColor(this.c().muted);
                }.layoutWeight(1).alignItems(HorizontalAlign.Center);
                Column({ space: 2 }) {
                  Text(this.previewRenamed.toString()).fontSize(20).fontWeight(FontWeight.Bold).fontColor(this.c().success);
                  Text('同名改名').fontSize(11).fontColor(this.c().muted);
                }.layoutWeight(1).alignItems(HorizontalAlign.Center);
                Column({ space: 2 }) {
                  Text(this.previewConflicts.toString()).fontSize(20).fontWeight(FontWeight.Bold)
                    .fontColor(this.previewConflicts > 0 ? this.c().error : this.c().muted);
                  Text('冲突').fontSize(11).fontColor(this.c().muted);
                }.layoutWeight(1).alignItems(HorizontalAlign.Center);
              }.width('100%').padding(12).backgroundColor(this.c().background).borderRadius(T.radiusSm);

              if (this.previewItems.length > 0) {
                Column({ space: 8 }) {
                  Row({ space: 8 }) {
                    Text(`已选 ${this.selectedPaths.length} / ${this.previewItems.length}` + (this.selectedPreviewBytes() > 0 ? ` · ${this.formatBytes(this.selectedPreviewBytes())}` : ''))
                      .fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.c().accent)
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1);
                    Button('全选', { buttonStyle: ButtonStyleMode.TEXTUAL }).width(40).height(32).fontSize(12).fontColor(this.c().accent).padding({ left: 6, right: 6, top: 3, bottom: 3 })
                      .onClick(() => { this.selectVisiblePreview(true); });
                    Button('反选', { buttonStyle: ButtonStyleMode.TEXTUAL }).width(40).height(32).fontSize(12).fontColor(this.c().muted).padding({ left: 6, right: 6, top: 3, bottom: 3 })
                      .onClick(() => { this.invertVisiblePreview(); });
                    Button('清空', { buttonStyle: ButtonStyleMode.TEXTUAL }).width(40).height(32).fontSize(12).fontColor(this.c().muted).padding({ left: 6, right: 2, top: 3, bottom: 3 })
                      .onClick(() => { this.selectVisiblePreview(false); });
                  }.width('100%').alignItems(VerticalAlign.Center);

                  if (this.previewFolders.length > 1) {
                    Scroll() {
                      Row({ space: 6 }) {
                        Button(`全部目录 (${this.previewItems.length})`)
                          .fontSize(11).height(32)
                          .fontColor(this.previewActiveFolder === '' ? this.c().onSolid : this.c().muted)
                          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                          .attributeModifier(new ControlSurface(this.previewActiveFolder === '' ? this.c().accent : this.c().background, this.c()))
                          .borderRadius(999)
                          .onClick(() => { this.previewActiveFolder = ''; this.previewPage = 0; });
                        ForEach(this.previewFolders, (folder: string) => {
                          Button(folder)
                            .fontSize(11).height(32)
                            .fontColor(this.previewActiveFolder === folder ? this.c().onSolid : this.c().ink)
                            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                            .attributeModifier(new ControlSurface(this.previewActiveFolder === folder ? this.c().accent : this.c().background, this.c()))
                            .borderRadius(999)
                            .onClick(() => { this.previewActiveFolder = folder; this.previewPage = 0; });
                        }, (folder: string) => folder)
                      }
                    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
                      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true });
                  }

                  if (this.previewItems.length > 8) {
                    Search({ placeholder: '按文件名或目录筛选…', value: this.previewQuery })
                      .width('100%').height(38).textFont({ size: 13 }).fontColor(this.c().ink)
                      .placeholderColor(this.c().muted).borderRadius(19)
                      .attributeModifier(new PanelSurface(this.c(), true))
                      .onChange((v: string) => { this.previewQuery = v; this.previewPage = 0; });
                  }

                  Scroll() {
                    Column({ space: 6 }) {
                      ForEach(this.filteredPreviewItems().slice(this.previewPage * 200, (this.previewPage + 1) * 200), (item: TransferSpec) => {
                        Row({ space: 10 }) {
                          Checkbox().select(this.isPreviewSelected(item.path))
                            .selectedColor(this.c().accent).unselectedColor(this.c().muted)
                            .width(20).height(20).margin(0)
                            .hitTestBehavior(HitTestMode.None).focusable(false).accessibilityLevel('no');
                          Column({ space: 2 }) {
                            Text(this.specBaseName(item.path))
                              .fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.c().ink)
                              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
                            Text((this.previewFolders.length > 1 ? this.specDir(item.path) + ' · ' : '') + (item.qualityLabel ? item.qualityLabel + ' · ' : '') + this.formatBytes(item.size))
                              .fontSize(11).fontColor(this.c().muted)
                              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
                          }.alignItems(HorizontalAlign.Start).layoutWeight(1);
                        }.width('100%').padding({ left: 10, right: 10, top: 8, bottom: 8 })
                          .backgroundColor(this.isPreviewSelected(item.path) ? this.c().progress : this.c().background)
                          .borderRadius(8)
                          .border({ width: 1, color: this.isPreviewSelected(item.path) ? this.c().accent : this.c().line })
                          .accessibilityGroup(true).accessibilityChecked(this.isPreviewSelected(item.path))
                          .onClick(() => { this.togglePreviewItem(item.path); });
                      }, (item: TransferSpec) => item.path + ':' + (this.isPreviewSelected(item.path) ? '1' : '0'))
                    }.width('100%')
                  }.width('100%').constraintSize({ maxHeight: 260 })
                    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true });
                  if (this.filteredPreviewItems().length > 200) {
                    Row({ space: 12 }) {
                      Button('上一页').fontSize(12).height(32).enabled(this.previewPage > 0).attributeModifier(new ControlSurface(this.c().primaryBtn, this.c())).fontColor(this.c().primaryBtnInk)
                        .onClick(() => { this.previewPage--; });
                      Text(`${this.previewPage + 1} / ${Math.ceil(this.filteredPreviewItems().length / 200)}`)
                        .fontSize(12).fontColor(this.c().muted);
                      Button('下一页').fontSize(12).height(32)
                        .enabled((this.previewPage + 1) * 200 < this.filteredPreviewItems().length).attributeModifier(new ControlSurface(this.c().primaryBtn, this.c())).fontColor(this.c().primaryBtnInk)
                        .onClick(() => { this.previewPage++; });
                    }.width('100%').justifyContent(FlexAlign.Center);
                  }
                }.width('100%').padding(10).backgroundColor(this.c().surfaceAlt).borderRadius(T.radiusSm)
                  .border({ width: 1, color: this.c().cardBorder });
              }

              Row({ space: 12 }) {
                LiquidButton({
                  label: '取消',
                  bgColor: this.c().surfaceAlt,
                  fgColor: this.c().ink,
                  rimColor: this.c().cardBorder,
                  shadowColor: this.c().cardShadow,
                  primary: false,
                  btnHeight: 44,
                  btnRadius: T.radiusSm,
                  fontSize: 14,
                  btnWidth: '100%',
                  onTap: () => { this.previewOpen = false; }
                }).layoutWeight(1);
                LiquidButton({
                  label: `确认下载 (${this.selectedPaths.length})`,
                  bgColor: this.c().accent,
                  fgColor: this.c().onSolid,
                  rimColor: this.c().cardBorder,
                  shadowColor: this.c().accentShadow,
                  primary: true,
                  disabled: this.busy || this.selectedPaths.length <= 0 || this.previewConflicts > 0,
                  btnHeight: 44,
                  btnRadius: T.radiusSm,
                  fontSize: 14,
                  btnWidth: '100%',
                  onTap: () => { this.confirm(); }
                }).layoutWeight(2);
              }.width('100%').constraintSize({ maxWidth: 480 });
            }.width('100%').padding({ top: 4 });
          }
        }.alignItems(HorizontalAlign.Start).padding(T.padding).width('100%')
          .borderRadius(T.radius).attributeModifier(new PanelSurface(this.c()));

        if (this.wide) {
          Row({ space: T.gap }) {
            this.statCard('活动任务', this.stats.active, this.c().accent, 1);
            this.statCard('排队文件', this.stats.waiting, this.c().ink, 1);
            this.statCard('已完成', this.stats.completed, this.c().success, 2);
            this.statCard('失败', this.stats.failed, this.c().error, 3);
          }.width('100%');
        } else {
          Row({ space: T.gap }) {
            this.statCard('活动任务', this.stats.active, this.c().accent, 1);
            this.statCard('排队文件', this.stats.waiting, this.c().ink, 1);
          }.width('100%');
          Row({ space: T.gap }) {
            this.statCard('已完成', this.stats.completed, this.c().success, 2);
            this.statCard('失败', this.stats.failed, this.c().error, 3);
          }.width('100%');
        }

        Column({ space: 12 }) {
          Row() {
            Text('最近下载').fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
            Blank()
            if (this.rows.length > 0) {
              Text('查看全部').fontSize(13).fontColor(this.c().accent)
                .onClick(() => { this.tab = 1; this.batch = ''; this.page = 0; });
            }
          }.width('100%');
          if (this.recentTasks().length === 0) {
            Text('暂无下载记录，复制或粘贴链接即可开始。').fontSize(13).fontColor(this.c().muted).padding({ top: 4, bottom: 4 });
          } else {
            ForEach(this.recentTasks(), (item: DownloadTask) => {
              Column({ space: 8 }) {
                Row({ space: 10 }) {
                  Column({ space: 4 }) {
                    Text(item.relativePath).fontSize(14).fontColor(this.c().ink).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
                    Text(`${this.displayState(item)} · ${this.fileProgressText(item)}`).fontSize(12).fontColor(this.c().muted)
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
                  }.alignItems(HorizontalAlign.Start).layoutWeight(1);
                  Text(item.total > 0 || item.status === TaskState.Completed ? `${this.percent(item)}%` : this.displayState(item))
                    .fontSize(12).fontWeight(FontWeight.Medium)
                    .fontColor(this.stateColor(item))
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .backgroundColor(this.stateBg(item)).borderRadius(999);
                }.width('100%');
                Progress({ value: this.fileProgressValue(item), total: 100, type: ProgressType.Linear })
                  .color(this.stateColor(item)).backgroundColor(this.c().progress).height(5).borderRadius(3).width('100%');
              }.width('100%').padding(12).backgroundColor(this.c().background).borderRadius(T.radiusSm)
                .hoverEffect(HoverEffect.Highlight)
                .onClick(() => { this.tab = 1; this.batch = ''; this.filter = 0; this.page = 0; });
            }, (item: DownloadTask) => item.id + ':' + item.status + ':' + item.received.toString() + ':' + item.total.toString() + ':' + item.speedBps.toString())
          }
        }.alignItems(HorizontalAlign.Start).padding(T.padding).width('100%')
          .borderRadius(T.radius).attributeModifier(new PanelSurface(this.c()));

        Text(`系统托管引擎 · 当前 ${this.maxThreads} 线程并发 · ${this.autoClipOn ? '已开启剪贴板自动识别' : '可点击右上角粘贴并识别'}`)
          .fontSize(12).fontColor(this.c().muted).padding({ left: 4, bottom: 8 });
      }.alignItems(HorizontalAlign.Start).width('100%').constraintSize({ maxWidth: 1000 }).padding(this.contentPadding())
    }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
  }

  @Builder taskSwipeDelete(t: DownloadTask) {
    Row() {
      Button('删除')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.c().onSolid)
        .attributeModifier(new ControlSurface(this.c().error, this.c()))
        .width(76)
        .height('100%')
        .borderRadius(T.radiusMd)
        .onClick(() => { this.removeDownloadTask(t.id); });
    }.padding({ left: 8 }).height('100%').alignItems(VerticalAlign.Center);
  }

  @Builder saveAsButton(id: string) {
    Button('另存', { type: ButtonType.Normal })
      .fontSize(13).fontWeight(FontWeight.Medium).height(36).padding({ left: 12, right: 12 })
      .borderRadius(10).backgroundColor(this.c().saveAsBlue).fontColor(Color.White)
      .onClick(() => { this.exportFile(id); });
  }

  @Builder taskRow(t: DownloadTask) {
    Column({ space: 0 }) {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          Row().width(4).height(44).borderRadius(2).backgroundColor(this.stateColor(t));
          Column({ space: 4 }) {
            Text(t.relativePath).fontSize(15).fontWeight(FontWeight.Medium).fontColor(this.c().ink)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
            Row({ space: 8 }) {
              Text(this.displayState(t)).fontSize(11).fontWeight(FontWeight.Medium)
                .fontColor(this.stateColor(t)).padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .backgroundColor(this.stateBg(t)).borderRadius(6);
              Text((t.qualityLabel ? t.qualityLabel + ' · ' : '') + this.fileProgressText(t))
                .fontSize(12).fontColor(t.status === TaskState.Running && t.speedBps > 0 ? this.c().accent : this.c().muted)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1);
            }.width('100%').alignItems(VerticalAlign.Center);
          }.alignItems(HorizontalAlign.Start).layoutWeight(1);

          if (t.status === TaskState.Completed) {
            if (this.isSavedOnlyInAlbum(t)) {
              Text('已存相册')
                .fontSize(12).fontWeight(FontWeight.Medium)
                .fontColor(this.c().success)
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .backgroundColor(this.c().successBg)
                .borderRadius(10);
            } else {
              Row({ space: 6 }) {
                if (t.albumPending) {
                  Text('存相册中…').fontSize(11).fontColor(this.c().accentInk)
                    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                    .backgroundColor(this.c().progress).borderRadius(8);
                }
                this.saveAsButton(t.id);
                Button('删除').fontSize(12).height(36).padding({ left: 10, right: 10 }).borderRadius(10).attributeModifier(new ControlSurface(this.c().errorBg, this.c())).fontColor(this.c().error)
                  .onClick(() => { this.deleteFile(t.id); });
              }
            }
          } else if (t.status === TaskState.Failed) {
            Button('重试').fontSize(13).height(38).borderRadius(10).attributeModifier(new ControlSurface(this.c().error, this.c())).fontColor(this.c().onSolid)
              .onClick(() => { this.retry(t.id); });
          } else if (t.status === TaskState.Pending || t.status === TaskState.Paused || t.status === TaskState.Running || t.status === TaskState.Waiting) {
            Button(t.status === TaskState.Paused ? '继续' : '暂停').fontSize(13).height(38).borderRadius(10)
              .attributeModifier(new ControlSurface(t.status === TaskState.Paused ? this.c().accent : this.c().surfaceAlt, this.c()))
              .fontColor(t.status === TaskState.Paused ? this.c().onSolid : this.c().ink)
              .onClick(() => { this.toggle(t.id); });
          }
        }.width('100%').alignItems(VerticalAlign.Center);

        Progress({ value: this.fileProgressValue(t), total: 100, type: ProgressType.Linear })
          .color(this.stateColor(t))
          .backgroundColor(this.c().progress)
          .height(6)
          .borderRadius(3)
          .width('100%');

        if (t.error) {
          Text(t.error).fontSize(12).fontColor(this.c().error).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis });
        }
        if (t.albumError && !t.albumPending) {
          Row({ space: 8 }) {
            Text(t.albumError).fontSize(12).fontColor(this.c().warning).maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1);
            if (t.status === TaskState.Completed && !t.savedToAlbum) {
              Button('重试存相册', { buttonStyle: ButtonStyleMode.TEXTUAL })
                .fontSize(12).height(34).padding({ left: 8, right: 8 }).fontColor(this.c().accentInk)
                .onClick(() => { this.retryAlbumForTask(t.id); });
            }
          }.width('100%')
        }
      }
      .padding({ left: 12, right: 14, top: 14, bottom: 14 })
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .onClick(() => {
        animateTo({ duration: T.motionFast, curve: Curve.EaseOut }, () => {
          this.peekId = this.peekId === t.id ? '' : t.id;
        });
      });

      if (this.peekId === t.id) {
        Column({ space: 4 }) {
          Text(`来源：${t.provider}   ·   批次：${t.batchId.slice(0, 8)}`).fontSize(12).fontColor(this.c().muted);
          Text(this.isSavedOnlyInAlbum(t) ? '位置：系统相册（下载目录副本已清理）' : `位置：${this.storagePath}/${t.relativePath}`)
            .fontSize(12).fontColor(this.c().muted);
          if (t.error) {
            Text(`原因：${t.error}`).fontSize(12).fontColor(this.c().error);
          } else if (t.albumError) {
            Text(`相册提示：${t.albumError}`).fontSize(12).fontColor(this.c().warning);
          }
        }.alignItems(HorizontalAlign.Start).width('100%')
          .padding({ left: 20, right: 16, top: 10, bottom: 12 })
          .backgroundColor(this.c().background)
          .border({ width: { top: 1 }, color: this.c().line });
      }
    }
    .width('100%')
    .borderRadius(T.radiusMd).clip(true)
    .attributeModifier(new PanelSurface(this.c()))
  }

  @Builder fileRow(t: DownloadTask) {
    Column({ space: 10 }) {
      Row({ space: 12 }) {
        Text(this.fileExt(t.relativePath)).fontSize(11).fontWeight(FontWeight.Bold).fontColor(this.c().accentInk)
          .width(46).height(46).textAlign(TextAlign.Center).backgroundColor(this.c().progress).borderRadius(T.radiusSm);
        Column({ space: 4 }) {
          Text(t.relativePath).fontSize(15).fontWeight(FontWeight.Medium).fontColor(this.c().ink)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
          Text(`${this.formatBytes(t.total)} · 来源 ${t.provider}`).fontSize(12).fontColor(this.c().muted);
        }.alignItems(HorizontalAlign.Start).layoutWeight(1);
        Row({ space: 8 }) {
          this.saveAsButton(t.id);
          Button('删除').fontSize(12).height(36).padding({ left: 10, right: 10 }).borderRadius(10).attributeModifier(new ControlSurface(this.c().errorBg, this.c())).fontColor(this.c().error)
            .onClick(() => { this.confirmDeleteId = this.confirmDeleteId === t.id ? '' : t.id; });
        }
      }.width('100%');
      if (this.confirmDeleteId === t.id) {
        Row({ space: 8 }) {
          Text('将从磁盘永久删除此文件，记录会保留在下载历史中。').fontSize(12).fontColor(this.c().error).layoutWeight(1);
          Button('取消').fontSize(12).height(32).borderRadius(8).attributeModifier(new ControlSurface(this.c().surfaceAlt, this.c())).fontColor(this.c().ink)
            .onClick(() => { this.confirmDeleteId = ''; });
          Button('确认删除').fontSize(12).height(32).borderRadius(8).attributeModifier(new ControlSurface(this.c().error, this.c())).fontColor(this.c().onSolid)
            .onClick(() => { this.deleteFile(t.id); });
        }.width('100%').padding(10).backgroundColor(this.c().errorBg).borderRadius(10);
      }
    }.width('100%').padding(14).borderRadius(T.radiusMd).attributeModifier(new PanelSurface(this.c()))
  }

  @Builder historyRow(h: HistoryEntry) {
    Row({ space: 12 }) {
      Text(this.fileExt(h.relativePath)).fontSize(11).fontWeight(FontWeight.Bold)
        .fontColor(h.status === 'deleted' ? this.c().muted : this.c().success)
        .width(44).height(44).textAlign(TextAlign.Center)
        .backgroundColor(h.status === 'deleted' ? this.c().surfaceAlt : this.c().successBg).borderRadius(T.radiusSm);
      Column({ space: 4 }) {
        Text(h.relativePath).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.c().ink)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
        Text(`${h.status === 'deleted' ? '文件已删' : (h.status === 'album' ? '已存相册' : '已完成')} · ${this.formatBytes(h.size)} · ${h.provider} · ${this.formatTime(h.finishedAt)}`)
          .fontSize(12).fontColor(this.c().muted).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
      }.alignItems(HorizontalAlign.Start).layoutWeight(1);
      Button('移除').fontSize(12).height(34).borderRadius(8).attributeModifier(new ControlSurface(this.c().surfaceAlt, this.c())).fontColor(this.c().muted)
        .onClick(() => { this.removeHistoryRow(h.id); });
    }.width('100%').padding(14).borderRadius(T.radiusMd).attributeModifier(new PanelSurface(this.c()))
  }

  @Builder pagination(count: number) {
    if (count > 50) {
      Row({ space: 12 }) {
        Button('上一页').height(38).borderRadius(10).attributeModifier(new ControlSurface(this.c().surface, this.c())).fontColor(this.c().ink)
          .enabled(this.page > 0).onClick(() => { this.page--; });
        Text(`${this.page + 1} / ${Math.max(1, Math.ceil(count / 50))}`).fontSize(13).fontColor(this.c().muted);
        Button('下一页').height(38).borderRadius(10).attributeModifier(new ControlSurface(this.c().surface, this.c())).fontColor(this.c().ink)
          .enabled((this.page + 1) * 50 < count).onClick(() => { this.page++; });
      }.width('100%').justifyContent(FlexAlign.Center).padding({ top: 4 })
    }
  }

  @Builder downloads() {
    Column({ space: T.gap }) {
      Row() {
        Text(this.tab === 2 ? '文件与历史' : '下载').fontSize(30).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
        Blank()
        if (this.tab === 1 && this.batch !== '') {
          Button('全部批次').fontSize(13).height(36).borderRadius(10)
            .attributeModifier(new ControlSurface(this.c().surface, this.c())).fontColor(this.c().ink)
            .onClick(() => { this.batch = ''; this.page = 0; });
        }
        if (this.tab === 2 && this.fileSubTab === 1 && this.historyList.length > 0) {
          Button('清空历史').fontSize(12).height(34).borderRadius(10)
            .attributeModifier(new ControlSurface(this.c().errorBg, this.c())).fontColor(this.c().error)
            .onClick(() => { this.clearAllHistory(); });
        }
      }.width('100%').alignItems(VerticalAlign.Center);

      if (this.tab === 1) {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            ForEach(['全部', '未完成', '完成', '失败'], (label: string, index: number) => {
              Button(label).fontSize(13).height(36).padding({ left: 4, right: 4 }).layoutWeight(1).borderRadius(18)
                .accessibilitySelected(this.filter === index)
                .attributeModifier(new ControlSurface(this.filter === index ? this.c().primaryBtn : this.c().background, this.c()))
                .fontColor(this.filter === index ? this.c().primaryBtnInk : this.c().ink)
                .onClick(() => {
                  animateTo({ duration: T.motionFast, curve: Curve.EaseOut }, () => {
                    this.filter = index;
                    this.page = 0;
                  });
                });
            }, (label: string) => label);
          }.width('100%').constraintSize({ maxWidth: 460 })
          Row({ space: 8 }) {
            if (this.stats.active > 0) {
              Text(`↓ ${this.formatSpeed(this.totalSpeed)}`).fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.c().accentInk)
                .padding({ left: 8, right: 8, top: 3, bottom: 3 }).backgroundColor(this.c().progress).borderRadius(999);
            }
            Text(`${this.stats.completed}/${this.stats.total} 完成 · ${this.stats.active} 进行中 · ${this.stats.failed} 失败`)
              .flexShrink(1).fontSize(12).fontColor(this.c().muted).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
          }.width('100%').justifyContent(FlexAlign.Center);

          if (this.batches.length > 1) {
            Scroll() {
              Row({ space: 6 }) {
                Button('全部批次').fontSize(11).height(28).borderRadius(999)
                  .attributeModifier(new ControlSurface(this.batch === '' ? this.c().accent : this.c().background, this.c()))
                  .fontColor(this.batch === '' ? this.c().onSolid : this.c().muted)
                  .onClick(() => { this.batch = ''; this.page = 0; });
                ForEach(this.batches.slice(0, 15), (b: BatchSummary) => {
                  Button(`${b.title} (${b.stats.total})`).fontSize(11).height(28).borderRadius(999)
                    .attributeModifier(new ControlSurface(this.batch === b.id ? this.c().accent : this.c().background, this.c()))
                    .fontColor(this.batch === b.id ? this.c().onSolid : this.c().muted)
                    .onClick(() => { this.batch = b.id; this.page = 0; });
                }, (b: BatchSummary) => b.id + ':' + b.stats.total.toString());
              }
            }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
              .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true });
          }
        }.padding(14).width('100%').borderRadius(T.radiusMd).attributeModifier(new PanelSurface(this.c()));
      } else {
        // 文件页：存储位置 + 已下载/下载历史切换
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text(this.storagePath).fontSize(12)
              .fontColor(this.systemDirReady ? this.c().success : this.c().warning).layoutWeight(1)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
            if (!this.systemDirReady) {
              Button('授权系统下载目录').fontSize(11).height(30).borderRadius(8)
                .attributeModifier(new ControlSurface(this.c().accent, this.c())).fontColor(this.c().onSolid)
                .onClick(() => { this.requestDownloadDir(); });
            }
          }.width('100%');
          Row({ space: 8 }) {
            Button(`已下载文件 (${this.localFileCount()})`).fontSize(13).height(38).borderRadius(19).padding({ left: 4, right: 4 }).layoutWeight(1)
              .attributeModifier(new ControlSurface(this.fileSubTab === 0 ? this.c().primaryBtn : this.c().background, this.c()))
              .fontColor(this.fileSubTab === 0 ? this.c().primaryBtnInk : this.c().ink)
              .onClick(() => { this.fileSubTab = 0; this.page = 0; });
            Button(`下载历史 (${this.historyList.length})`).fontSize(13).height(38).borderRadius(19).padding({ left: 4, right: 4 }).layoutWeight(1)
              .attributeModifier(new ControlSurface(this.fileSubTab === 1 ? this.c().primaryBtn : this.c().background, this.c()))
              .fontColor(this.fileSubTab === 1 ? this.c().primaryBtnInk : this.c().ink)
              .onClick(() => { this.fileSubTab = 1; this.page = 0; });
          }.width('100%').constraintSize({ maxWidth: 460 });
          if (this.fileSubTab === 0) {
            Text(`当前列表总计 ${this.formatBytes(this.completedBytes())}`).fontSize(12).fontColor(this.c().muted);
          }
        }.padding(14).width('100%').borderRadius(T.radiusMd).attributeModifier(new PanelSurface(this.c()));
      }

      if (this.tab === 2 && this.fileSubTab === 1) {
        if (this.historyList.length === 0) {
          Column({ space: 10 }) {
            Text('暂无下载历史').fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.c().ink);
            Text('完成下载或登录后同步的历史记录会显示在这里。').fontSize(13).fontColor(this.c().muted);
          }.alignItems(HorizontalAlign.Center).justifyContent(FlexAlign.Center)
            .width('100%').layoutWeight(1).borderRadius(T.radius).attributeModifier(new PanelSurface(this.c()));
        } else {
          List({ space: 10 }) {
            ForEach(this.historyList.slice(this.page * 50, (this.page + 1) * 50), (h: HistoryEntry) => {
              ListItem() { this.historyRow(h); }
            }, (h: HistoryEntry) => h.id + ':' + h.status + ':' + h.finishedAt.toString())
          }.layoutWeight(1).width('100%').edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true });
          this.pagination(this.historyList.length);
        }
      } else if (this.visible().length === 0) {
        Column({ space: 12 }) {
          Text(this.tab === 2 ? '还没有已完成的文件' : '当前筛选下没有任务').fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.c().ink);
          Button('新建下载').height(44).padding({ left: 24, right: 24 }).borderRadius(T.radiusSm).attributeModifier(new ControlSurface(this.c().primaryBtn, this.c())).fontColor(this.c().primaryBtnInk)
            .onClick(() => { this.tab = 0; });
        }.alignItems(HorizontalAlign.Center).justifyContent(FlexAlign.Center)
          .width('100%').layoutWeight(1).borderRadius(T.radius).attributeModifier(new PanelSurface(this.c()));
      } else if (this.tab === 2) {
        List({ space: 10 }) {
          ForEach(this.visible().slice(this.page * 50, (this.page + 1) * 50), (task: DownloadTask) => {
            ListItem() { this.fileRow(task); }
          }, (task: DownloadTask) => task.id + ':' + task.updatedAt.toString() + ':' + (this.confirmDeleteId === task.id ? '1' : '0'))
        }.layoutWeight(1).width('100%').edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true });
        this.pagination(this.visible().length);
      } else {
        List({ space: 10 }) {
          ForEach(this.visible().slice(this.page * 50, (this.page + 1) * 50), (task: DownloadTask) => {
            ListItem() { this.taskRow(task); }
              .swipeAction({ end: this.taskSwipeDelete(task) })
          }, (task: DownloadTask) => task.id + ':' + task.status + ':' + task.received.toString() + ':' + task.total.toString() + ':' + task.speedBps.toString() + ':' + task.error + ':' + (task.savedToAlbum ? '1' : '0') + ':' + (task.albumPending ? '1' : '0') + ':' + (task.albumCleanupPending ? '1' : '0') + ':' + task.albumError + ':' + (this.peekId === task.id ? '1' : '0'))
        }.layoutWeight(1).width('100%').edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true });
        this.pagination(this.visible().length);
      }
    }.alignItems(HorizontalAlign.Start).padding(this.contentPadding()).width('100%').layoutWeight(1)
  }

  private stopLoginPoll(): void {
    if (this.loginPollTimer >= 0) {
      clearInterval(this.loginPollTimer);
      this.loginPollTimer = -1;
    }
  }

  private openPlatformLogin(opt: AccountOption): void {
    this.stopLoginPoll();
    this.loginUserAgent = opt.userAgent;
    this.loginVisitedUrls = [opt.loginUrl];
    this.loginGuestBaseline = '';
    this.loginBaselineCaptured = false;
    this.loginLastCandidate = '';
    this.loginStableCount = 0;
    this.loginKey = opt.key;
    this.loginLabel = opt.label;
    this.loginUrl = opt.loginUrl;
    this.loginHint = '请在下方官方页面完成登录，检测到完整授权后会自动保存。';
    this.loginController = new webview.WebviewController();
    this.loginOpen = true;
    // 每 1.5 秒检测登录态，完整凭证自动保存。
    this.loginPollTimer = setInterval(() => {
      this.pollLoginCookie();
    }, 1500);
  }

  private closePlatformLogin(): void {
    this.resumeShareDownload = false;
    this.stopLoginPoll();
    try { this.loginController.stop(); } catch (_) {}
    this.loginOpen = false;
    this.resumeAuthInput = '';
    this.loginVisitedUrls = [];
    this.loginGuestBaseline = '';
    this.loginBaselineCaptured = false;
    this.loginLastCandidate = '';
    this.loginStableCount = 0;
    this.loginKey = '';
    this.loginLabel = '';
    this.loginUrl = '';
    if (this.modalQueue.length > 0) {
      if (this.modalDrainTimer >= 0) clearTimeout(this.modalDrainTimer);
      this.modalDrainTimer = setTimeout(() => {
        this.modalDrainTimer = -1;
        this.drainModalQueue();
      }, 180);
    }
  }

  private recordLoginUrl(url: string): void {
    if (!url || !/^https?:\/\//i.test(url)) return;
    if (!this.loginVisitedUrls.includes(url)) {
      this.loginVisitedUrls.push(url);
    }
    const m = /^https?:\/\/[^/]+/i.exec(url);
    if (m && m[0]) {
      const origin = m[0] + '/';
      if (!this.loginVisitedUrls.includes(origin)) {
        this.loginVisitedUrls.push(origin);
      }
    }
  }

  private async fetchCookiesForUrl(url: string): Promise<string[]> {
    const out: string[] = [];
    if (!url) return out;
    try {
      const syncVal = webview.WebCookieManager.fetchCookieSync(url, false);
      if (syncVal) out.push(syncVal);
    } catch (_) {}
    try {
      const asyncVal = await webview.WebCookieManager.fetchCookie(url);
      if (asyncVal) out.push(asyncVal);
    } catch (_) {}
    return out;
  }

  private async samplePlatformCookie(opt: AccountOption, includeVisited: boolean): Promise<string> {
    try { await webview.WebCookieManager.saveCookieAsync(); } catch (_) {}
    // 百度网盘严格对齐 YunX BaiduConstants.extractCookies：先从 pan.baidu.com 确认 Pan 域 STOKEN，再合并 baidu.com 根域。
    if (opt.key === 'baidu') {
      const panParts: string[] = [];
      for (const u of ['https://pan.baidu.com', 'https://pan.baidu.com/', 'https://pan.baidu.com/disk/main']) {
        const list = await this.fetchCookiesForUrl(u);
        for (const c of list) panParts.push(c);
      }
      const panMerged = mergeCookieStrings(panParts);
      if (!hasCookieKey(panMerged, 'STOKEN') && !includeVisited) {
        return panMerged;
      }
      const rootParts = await this.fetchCookiesForUrl('https://baidu.com');
      const all: string[] = [panMerged];
      for (const c of rootParts) all.push(c);
      return mergeCookieStrings(all);
    }

    const urlsToCheck: string[] = [];
    for (const u of opt.cookieUrls) {
      if (!urlsToCheck.includes(u)) urlsToCheck.push(u);
    }
    if (includeVisited) {
      for (const u of this.loginVisitedUrls) {
        if (!urlsToCheck.includes(u)) urlsToCheck.push(u);
      }
      try {
        const curUrl = this.loginController.getUrl();
        this.recordLoginUrl(curUrl);
        if (curUrl && /^https?:\/\//i.test(curUrl) && !urlsToCheck.includes(curUrl)) {
          urlsToCheck.push(curUrl);
        }
      } catch (_) {}
    }
    const parts: string[] = [];
    for (const u of urlsToCheck) {
      const fetched = await this.fetchCookiesForUrl(u);
      for (const c of fetched) parts.push(c);
    }
    if (includeVisited) {
      try {
        const rawDocCookie = await this.loginController.runJavaScript('document.cookie');
        if (rawDocCookie) {
          const parsed = JSON.parse(rawDocCookie) as string;
          if (typeof parsed === 'string' && parsed.trim()) parts.push(parsed.trim());
        }
      } catch (_) {}
    }
    return mergeCookieStrings(parts);
  }

  private async pollLoginCookie(): Promise<void> {
    if (!this.loginOpen || !this.loginKey || this.loginSaving) return;
    const opt = findAccountOption(this.loginKey);
    if (!opt) return;
    try {
      const sampled = await this.samplePlatformCookie(opt, false);
      if (!sampled || !this.loginOpen || this.loginKey !== opt.key) return;
      if (this.resumeAuthInput && sampled === getAccountCookie(opt.key)) return;
      if (opt.needsGuestBaseline) {
        if (!this.loginBaselineCaptured) return;
        if (sampled === this.loginGuestBaseline) return;
      }
      if (!isCookieComplete(opt, sampled)) {
        this.loginLastCandidate = '';
        this.loginStableCount = 0;
        return;
      }
      if (sampled === this.loginLastCandidate) {
        this.loginStableCount++;
      } else {
        this.loginLastCandidate = sampled;
        this.loginStableCount = 1;
      }
      if (this.loginStableCount < opt.stableSamples) return;
      await this.confirmCapturedCookie(sampled);
    } catch (_) {}
  }

  private async capturePlatformCookie(): Promise<void> {
    const opt = findAccountOption(this.loginKey);
    if (!opt) { this.closePlatformLogin(); return; }
    try {
      try { await webview.WebCookieManager.saveCookieAsync(); } catch (_) {}
      const merged = await this.samplePlatformCookie(opt, true);
      const keys = merged
        ? merged.split(';').map((s: string) => s.trim().split('=')[0]).filter((s: string) => s.length > 0)
        : [];
      const complete = isCookieComplete(opt, merged);
      if (complete) await this.confirmCapturedCookie(merged);
      else this.loginHint = `尚未检测到完整授权（已读取 ${keys.length} 项会话），请完成登录后重试。`;
    } catch (e) {
      this.loginHint = (e as Error).message || '读取 Cookie 失败，请重试';
    }
  }

  private async confirmCapturedCookie(raw?: string): Promise<void> {
    const opt = findAccountOption(this.loginKey);
    if (!opt) { this.closePlatformLogin(); return; }
    if (this.loginSaving) return;
    this.loginSaving = true;
    try {
      const cleaned = (raw || '').trim();
      if (!isCookieComplete(opt, cleaned)) {
        this.loginHint = '尚未获取到完整授权，请在官方页面完成登录。';
        return;
      }
      const firstAuthorization = !ACCOUNT_OPTIONS.some((entry: AccountOption): boolean => hasAccountCookie(entry.key));
      await setAccountCookie(opt.key, cleaned);
      this.accountVersion++;
      this.refreshAuthorizedAccounts();
      const label = opt.label;
      const resume = this.resumeAuthInput.length > 0 && this.input === this.resumeAuthInput;
      const autoDownload = this.resumeShareDownload;
      this.closePlatformLogin();
      const uid = getHuaweiAccount().unionId;
      if (uid && this.service) {
        this.service.syncAccountCookies(uid, true).catch((e: Error) => { appLog.report(Issue.Sync, e); });
        this.scheduleAutoSync(1000, true);
        this.setNotice(`${label} 登录会话已保存，正在尝试同步`, false);
      } else {
        this.setNotice(`${label} 登录会话已保存（登录华为账号后可跨设备加密同步）`, false);
      }
      if (firstAuthorization && !isHuaweiSignedIn()) this.enqueueModal('hwLogin');
      if (resume) this.preview(autoDownload);
    } catch (e) {
      appLog.report(Issue.Session, e as Object);
      this.loginHint = (e as Error).message || '保存会话失败，请重新登录';
    } finally {
      this.loginSaving = false;
    }
  }

  private async removeAccount(key: string): Promise<void> {
    try {
      await clearAccountCookie(key);
      this.accountVersion++;
      this.refreshAuthorizedAccounts();
      const uid = getHuaweiAccount().unionId;
      if (uid && this.service) {
        this.service.syncAccountCookies(uid, true).catch((e: Error) => { appLog.report(Issue.Sync, e); });
        this.scheduleAutoSync(1000, true);
      }
      this.setNotice('已退出该平台账号', false);
    } catch (e) {
      appLog.report(Issue.Session, e as Object);
      this.setNotice('退出账号失败', true);
    }
  }

  private maskedLoginDomain(opt: AccountOption): string {
    const match = /^https?:\/\/(?:[^./]+\.)?([^./]+)\.([a-z]+)(?:\/|$)/i.exec(opt.loginUrl);
    if (!match) return '****';
    return match[1].substring(0, 1) + '*'.repeat(Math.max(2, match[1].length - 1)) + '.' + match[2];
  }

  private refreshAuthorizedAccounts(): void {
    this.authorizedAccountKeys = ACCOUNT_OPTIONS.filter((opt: AccountOption): boolean => hasAccountCookie(opt.key))
      .map((opt: AccountOption): string => opt.key);
  }

  @Builder accounts() {
    Scroll() {
      Column({ space: T.gap }) {
        Text('账号').fontSize(30).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
        Text('解析需要授权的链接时，会引导你前往对应官方页面。完成授权后自动保存会话；登录华为账号后可加密跨设备同步。')
          .fontSize(13).fontColor(this.c().muted).lineHeight(19);
        if (this.authorizedAccountKeys.length === 0) {
          Text('暂无已授权平台').fontSize(14).fontColor(this.c().muted).padding(18);
        }
        ForEach(ACCOUNT_OPTIONS.filter((opt: AccountOption): boolean => this.authorizedAccountKeys.includes(opt.key)), (opt: AccountOption) => {
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Text(this.maskedLoginDomain(opt)).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.c().ink).layoutWeight(1);
              Text('已授权')
                .fontSize(11).fontWeight(FontWeight.Medium)
                .fontColor(this.c().success)
                .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                .backgroundColor(this.c().successBg)
                .borderRadius(999);
            }.width('100%');
            Text('授权会话保存在本机').fontSize(12).fontColor(this.c().muted);
            Row({ space: 8 }) {
              LiquidButton({
                label: '重新授权',
                bgColor: this.c().primaryBtn,
                fgColor: this.c().primaryBtnInk,
                rimColor: this.c().cardBorder,
                shadowColor: this.c().cardShadow,
                primary: true,
                alwaysGlow: true,
                btnHeight: 38,
                btnRadius: 10,
                fontSize: 13,
                onTap: () => { this.openPlatformLogin(opt); }
              });
              if (hasAccountCookie(opt.key)) {
                LiquidButton({
                  label: '退出',
                  bgColor: this.c().errorBg,
                  fgColor: this.c().errorInk,
                  rimColor: this.c().cardBorder,
                  shadowColor: this.c().cardShadow,
                  primary: false,
                  btnHeight: 38,
                  btnRadius: 10,
                  fontSize: 12,
                  onTap: () => { this.removeAccount(opt.key); }
                });
              }
            }
          }.alignItems(HorizontalAlign.Start).padding(18).width('100%').borderRadius(T.radiusMd).attributeModifier(new PanelSurface(this.c()))
        }, (opt: AccountOption) => opt.key + ':' + this.accountVersion.toString())
      }.alignItems(HorizontalAlign.Start).padding(this.contentPadding()).width('100%').constraintSize({ maxWidth: 1000 })
    }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
  }

  @Builder threadRow(options: number[]) {
    Row({ space: 6 }) {
      ForEach(options, (n: number) => {
        LiquidButton({
          label: n.toString(),
          bgColor: this.darkMode
            ? (this.maxThreads === n ? this.c().primaryBtn : this.c().background)
            : (this.maxThreads === n ? this.c().accent : this.c().threadFill),
          fgColor: this.maxThreads === n ? this.c().primaryBtnInk : this.c().ink,
          rimColor: this.darkMode ? this.c().cardBorder
            : (this.maxThreads === n ? this.c().threadSelectedRim : this.c().threadRim),
          shadowColor: !this.darkMode && this.maxThreads === n ? this.c().accentShadow : this.c().cardShadow,
          primary: this.maxThreads === n,
          alwaysGlow: this.maxThreads === n,
          btnHeight: 38,
          btnRadius: 10,
          fontSize: 13,
          padX: 4,
          btnWidth: '100%',
          onTap: () => { this.updateThreads(n); }
        }).layoutWeight(1);
      }, (n: number) => n.toString() + (this.darkMode ? '-dark' : '-light'))
    }.width('100%').constraintSize({ maxWidth: 560 })
  }

  @State private changingSetting: string = '';
  @State private pendingSetting: boolean = false;

  private switchValue(key: string): boolean {
    if (this.changingSetting === key) return this.pendingSetting;
    if (key === 'album') return this.autoSaveAlbumOn;
    if (key === 'clipboard') return this.autoClipOn;
    return this.liveOn;
  }

  private async changeSetting(key: string, value: boolean): Promise<void> {
    if (this.changingSetting || this.busy) return;
    this.pendingSetting = value;
    this.changingSetting = key;
    try {
      if (key === 'album') await this.toggleAutoSaveAlbum();
      else if (key === 'clipboard') await this.toggleAutoClipboard();
      else await this.toggleLiveProgress();
    } catch (_) {
      this.setNotice('设置未保存，请检查系统权限后重试', true);
    } finally {
      this.changingSetting = '';
    }
  }

  @Builder settingSwitch(title: string, key: string) {
    Row({ space: 12 }) {
      Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.c().ink).layoutWeight(1);
      Toggle({ type: ToggleType.Switch, isOn: this.switchValue(key) })
        .accessibilityText(title).selectedColor(this.c().accent).enabled(!this.busy && !this.changingSetting)
        .onChange((value: boolean) => { if (this.switchValue(key) !== value) this.changeSetting(key, value); });
    }.width('100%').constraintSize({ minHeight: 40 })
  }

  @Builder settingLink(title: string, detail: string, action: () => void) {
    Row({ space: 12 }) {
      Column({ space: 5 }) {
        Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.c().ink);
        Text(detail).fontSize(12).fontColor(this.c().muted);
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Text('›').fontSize(24).fontColor(this.c().controlMuted)
    }.width('100%').padding(18).borderRadius(T.radiusMd).attributeModifier(new PanelSurface(this.c()))
      .accessibilityGroup(true).hoverEffect(HoverEffect.Highlight).onClick(action)
  }

  @Builder settings() {
    Scroll() {
      Column({ space: T.gap }) {
        Text('设置').fontSize(30).fontWeight(FontWeight.Bold).fontColor(this.c().ink);

        // 1. 华为账号登录与下载历史同步
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            Text('华为账号与历史同步').fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.c().ink).layoutWeight(1);
            Text(this.hwSignedIn ? '已登录' : '未登录')
              .fontSize(11).fontWeight(FontWeight.Medium)
              .fontColor(this.hwSignedIn ? this.c().success : this.c().muted)
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .backgroundColor(this.hwSignedIn ? this.c().successBg : this.c().surfaceAlt)
              .borderRadius(999);
          }.width('100%');
          if (this.hwSignedIn) {
            Row({ space: 12 }) {
              if (this.hwAvatarSrc) {
                Image(this.hwAvatarSrc)
                  .width(48).height(48).borderRadius(24)
                  .objectFit(ImageFit.Cover)
                  .backgroundColor(this.c().surfaceAlt)
                  .border({ width: 1, color: this.c().cardBorder })
                  .onError(() => { this.hwAvatarSrc = ''; });
              } else {
                Stack({ alignContent: Alignment.Center }) {
                  Text(this.hwNickName ? this.hwNickName.substring(0, 1) : '华')
                    .fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.c().accentInk);
                }.width(48).height(48).borderRadius(24)
                  .backgroundColor(this.c().progress)
                  .border({ width: 1, color: this.c().cardBorder });
              }
              Column({ space: 3 }) {
                Text(this.hwNickName || '华为账号用户')
                  .fontSize(15).fontWeight(FontWeight.Bold).fontColor(this.c().ink)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
                Text(`ID：${this.hwUserLabel}`)
                  .fontSize(12).fontColor(this.c().muted)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
                Text(`${this.hwSyncedLabel} · 共 ${this.historyList.length} 条下载记录`)
                  .fontSize(12).fontColor(this.c().accent)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
              }.alignItems(HorizontalAlign.Start).layoutWeight(1);
            }.width('100%').alignItems(VerticalAlign.Center);
            Text(this.hwCloudReady ? '同步引擎：Cloudflare 云数据库（免云空间会员 · 跨设备同步）' : `同步状态：${this.hwCloudHint}`)
              .fontSize(11).fontColor(this.hwCloudReady ? this.c().success : this.c().muted).lineHeight(16);
            if (!this.hwNickName && !this.hwAvatarSrc) {
              LiquidButton({
                label: '授权获取头像与昵称',
                bgColor: this.c().surfaceAlt,
                fgColor: this.c().accentInk,
                rimColor: this.c().cardBorder,
                shadowColor: this.c().cardShadow,
                primary: false,
                disabled: this.busy,
                btnHeight: 36,
                btnRadius: 10,
                fontSize: 12,
                btnWidth: this.wide ? 208 : '100%',
                onTap: () => { this.requestHuaweiLogin(); }
              });
            }
            Flex({ wrap: FlexWrap.Wrap }) {
              LiquidButton({
                label: '立即同步',
                bgColor: this.c().accent,
                fgColor: this.c().onSolid,
                rimColor: this.c().cardBorder,
                shadowColor: this.c().accentShadow,
                primary: true,
                alwaysGlow: true,
                disabled: this.busy,
                btnHeight: 38,
                btnRadius: 10,
                fontSize: 13,
                onTap: () => { this.syncNow(); }
              }).margin({ right: 8, bottom: 8 });
              LiquidButton({
                label: '查看历史',
                bgColor: this.c().surfaceAlt,
                fgColor: this.c().ink,
                rimColor: this.c().cardBorder,
                shadowColor: this.c().cardShadow,
                primary: false,
                btnHeight: 38,
                btnRadius: 10,
                fontSize: 13,
                onTap: () => { this.tab = 2; this.fileSubTab = 1; this.page = 0; }
              }).margin({ right: 8, bottom: 8 });
              LiquidButton({
                label: '退出',
                bgColor: this.c().errorBg,
                fgColor: this.c().errorInk,
                rimColor: this.c().cardBorder,
                shadowColor: this.c().cardShadow,
                primary: false,
                btnHeight: 38,
                btnRadius: 10,
                fontSize: 13,
                onTap: () => { this.logoutHuawei(); }
              }).margin({ bottom: 8 });
            }.width('100%')
          } else {
            Text('登录华为账号后，将展示你的头像、昵称与账号 ID，并跨设备同步下载历史与加密账号会话（不占用户云空间）。')
              .fontSize(12).fontColor(this.c().muted).lineHeight(18);
            LiquidButton({
              label: '华为账号登录',
              bgColor: this.c().accent,
              fgColor: this.c().onSolid,
              rimColor: this.c().cardBorder,
              shadowColor: this.c().accentShadow,
              primary: true,
              disabled: this.busy,
              btnHeight: 44,
              btnRadius: T.radiusSm,
              fontSize: 14,
              btnWidth: this.wide ? 208 : '100%',
              onTap: () => { this.requestHuaweiLogin(); }
            });
          }
        }.alignItems(HorizontalAlign.Start).padding(18).width('100%').borderRadius(T.radius).attributeModifier(new PanelSurface(this.c()));

        Row({ space: 8 }) {
          Text('背景颜色').fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.c().ink).layoutWeight(1);
          Select([{ value: '深色' }, { value: '白色' }, { value: '跟随系统' }])
            .attributeModifier(new MenuSurface(this.c()))
            .selected(this.appearance)
            .value(this.appearance === 2 ? '跟随系统' : (this.appearance === 1 ? '白色' : '深色'))
            .fontColor(this.c().ink).borderRadius(10)
            .onSelect((index: number) => { selectAppearance(index); });
        }.width('100%').padding(18).borderRadius(T.radiusMd).attributeModifier(new PanelSurface(this.c()));

        // 2. 下载线程数设置
        Column({ space: 12 }) {
          Row() {
            Text('分片并发线程数').fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
            Blank()
            Text(`当前 ${this.maxThreads} 线程`).fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.c().accent);
          }.width('100%').constraintSize({ maxWidth: 560 });
          Text('直接控制单文件 HTTP Range 多分片并发线程数（1 为单连接；2～512 按选定分片并发拉取，不支持 Range 时自动降级）。')
            .fontSize(12).fontColor(this.c().muted).lineHeight(18);
          this.threadRow([1, 2, 4, 8, 16]);
          this.threadRow([32, 64, 128, 256, 512]);
        }.alignItems(HorizontalAlign.Start).padding(18).width('100%').borderRadius(T.radiusMd).attributeModifier(new PanelSurface(this.c()));

        // 3. 存储目录设置
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text('下载保存目录').fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.c().ink).layoutWeight(1);
            Text(this.systemDirReady ? '系统目录' : '应用沙箱')
              .fontSize(11).fontWeight(FontWeight.Medium)
              .fontColor(this.systemDirReady ? this.c().success : this.c().warning)
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .backgroundColor(this.systemDirReady ? this.c().successBg : this.c().warningBg)
              .borderRadius(999);
          }.width('100%');
          Text(this.storagePath).fontSize(12).fontColor(this.c().muted);
          if (!this.systemDirReady) {
            Button('授权系统下载目录').fontSize(13).height(38).borderRadius(10)
              .attributeModifier(new ControlSurface(this.c().accent, this.c())).fontColor(this.c().onSolid)
              .onClick(() => { this.requestDownloadDir(); });
          }
        }.alignItems(HorizontalAlign.Start).padding(18).width('100%').borderRadius(T.radiusMd).attributeModifier(new PanelSurface(this.c()));

        // 4. 下载进度与完成通知
        Column({ space: 10 }) {
          this.settingSwitch('下载进度与完成通知', 'notifications');
          Text(this.liveLabel).fontSize(12).fontColor(this.c().muted).lineHeight(18);
          Flex({ wrap: FlexWrap.Wrap }) {
            if (DOWNLOAD_LIVE_VIEW_ENABLED) {
              LiquidButton({
                label: '检查实况窗',
                bgColor: this.c().accent,
                fgColor: this.c().onSolid,
                rimColor: this.c().cardBorder,
                shadowColor: this.c().accentShadow,
                primary: true,
                btnHeight: 38,
                btnRadius: 10,
                fontSize: 13,
                onTap: () => { this.checkLiveView(); }
              }).margin({ right: 8, bottom: 8 });
            }
            LiquidButton({
              label: '测试横幅',
              bgColor: this.c().surfaceAlt,
              fgColor: this.c().ink,
              rimColor: this.c().cardBorder,
              shadowColor: this.c().cardShadow,
              btnHeight: 38,
              btnRadius: 10,
              fontSize: 13,
              onTap: () => { this.testNotify(); }
            }).margin({ right: 8, bottom: 8 });
            LiquidButton({
              label: '通知设置',
              bgColor: this.c().surfaceAlt,
              fgColor: this.c().ink,
              rimColor: this.c().cardBorder,
              shadowColor: this.c().cardShadow,
              primary: false,
              btnHeight: 38,
              btnRadius: 10,
              fontSize: 13,
              onTap: () => { this.openNotifySettings(); }
            }).margin({ bottom: 8 });
          }.width('100%')
        }.alignItems(HorizontalAlign.Start).padding(18).width('100%').borderRadius(T.radiusMd).attributeModifier(new PanelSurface(this.c()));

        this.settingLink('错误日志', '仅在本机保留最近 100 条记录', () => { this.showErrorHistory(); });

        // 4.5 自动存入系统相册开关（默认关闭，开启时申请 WRITE_IMAGEVIDEO 权限）
        Column({ space: 10 }) {
          this.settingSwitch('自动存入系统相册', 'album');
          Text('开启后，下载的图片与视频（含 WebP 自动兼容转换）将自动保存到系统相册，确认保存成功后自动清理下载目录副本；保存失败或未获授权时保留原文件。')
            .fontSize(12).fontColor(this.c().muted).lineHeight(18);
        }.alignItems(HorizontalAlign.Start).padding(18).width('100%').borderRadius(T.radiusMd).attributeModifier(new PanelSurface(this.c()));

        // 4.6 视频清晰度选择（下拉菜单，默认最高）
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text('视频清晰度').fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.c().ink).layoutWeight(1);
            Select(this.qualitySelectOptions())
              .attributeModifier(new MenuSurface(this.c()))
              .selected(this.qualityIndex())
              .value(this.qualityLabel(this.videoQuality))
              .font({ size: 13, weight: FontWeight.Medium })
              .fontColor(this.c().ink)
              .selectedOptionFont({ size: 13, weight: FontWeight.Medium })
              .selectedOptionFontColor(this.c().accent)
              .optionFont({ size: 13, weight: FontWeight.Regular })
              .optionFontColor(this.c().ink)
              .borderRadius(10)
              .onSelect((index: number) => {
                this.updateVideoQuality(index);
              });
          }.width('100%').alignItems(VerticalAlign.Center);
          Text('默认优先选择平台提供的最高可用清晰度；对提供多档清晰度的视频来源（如抖音、哔哩哔哩）可按所选上限解析下载。')
            .fontSize(12).fontColor(this.c().muted).lineHeight(18);
        }.alignItems(HorizontalAlign.Start).padding(18).width('100%').borderRadius(T.radiusMd).attributeModifier(new PanelSurface(this.c()));

        // 4.7 剪贴板自动识别开关（默认关闭，用户主动开启时才申请读取剪贴板权限）
        Column({ space: 10 }) {
          this.settingSwitch('剪贴板自动识别', 'clipboard');
          Text('开启后，切回 FlowGet 时将自动检测剪贴板中的分享链接并弹窗引导下载；关闭时仅在点击首页「粘贴并识别」时读取。')
            .fontSize(12).fontColor(this.c().muted).lineHeight(18);
        }.alignItems(HorizontalAlign.Start).padding(18).width('100%').borderRadius(T.radiusMd).attributeModifier(new PanelSurface(this.c()));

        // 5. 关于
        Column({ space: 10 }) {
          Row() {
            Text('关于 FlowGet').fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.c().ink);
            Blank()
            Text(this.displayVersion).fontSize(12).fontColor(this.c().accent);
          }.width('100%');
          Text('支持直链、抖音、快手、微博、小红书、B 站、夸克、UC、GitHub Release、Dropbox、PeerTube 本地解析与下载管理。')
            .fontSize(12).fontColor(this.c().muted).lineHeight(18);
          Text('仅支持本人合法授权的公开或个人内容下载，遵守各平台服务端限制。').fontSize(12).fontColor(this.c().muted);
          LiquidButton({
            label: this.updateChecking ? '正在检查更新…' : '检查新版本',
            bgColor: this.c().surfaceAlt,
            fgColor: this.c().accentInk,
            rimColor: this.c().cardBorder,
            shadowColor: this.c().cardShadow,
            primary: false,
            disabled: this.updateChecking,
            btnHeight: 38,
            btnRadius: 10,
            fontSize: 13,
            onTap: () => { this.checkAppUpdate(true); }
          });
        }.alignItems(HorizontalAlign.Start).padding(18).width('100%').borderRadius(T.radiusMd).attributeModifier(new PanelSurface(this.c()));

        this.settingLink('联系作者', '邮箱与交流群', () => { this.enqueueModal('contact'); });
      }.alignItems(HorizontalAlign.Start).padding(this.contentPadding()).width('100%').constraintSize({ maxWidth: 1000 })
    }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
  }

  @Builder loginSheet() {
    Column() {
      Row({ space: 6 }) {
        Button('取消').fontSize(12).height(34).borderRadius(10).padding({ left: 10, right: 10 })
          .attributeModifier(new ControlSurface(this.c().surfaceAlt, this.c())).fontColor(this.c().ink)
          .onClick(() => { this.closePlatformLogin(); });
        Button('后退').fontSize(12).height(34).borderRadius(10).padding({ left: 8, right: 8 })
          .attributeModifier(new ControlSurface(this.c().surfaceAlt, this.c())).fontColor(this.c().muted)
          .onClick(() => { try { if (this.loginController.accessBackward()) this.loginController.backward(); } catch (_) {} });
        Button('刷新').fontSize(12).height(34).borderRadius(10).padding({ left: 8, right: 8 })
          .attributeModifier(new ControlSurface(this.c().surfaceAlt, this.c())).fontColor(this.c().muted)
          .onClick(() => { try { this.loginController.refresh(); } catch (_) {} });
        Text(`登录 ${this.loginLabel}`).fontSize(15).minFontSize(11).maxFontSize(15).fontWeight(FontWeight.Bold).fontColor(this.c().ink)
          .layoutWeight(1).textAlign(TextAlign.Center).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis });
        Button('保存').fontSize(12).height(34).borderRadius(10).padding({ left: 10, right: 10 })
          .attributeModifier(new ControlSurface(this.c().accent, this.c())).fontColor(this.c().onSolid)
          .onClick(() => { this.capturePlatformCookie(); });
      }.width('100%').padding({ left: 10, right: 10, top: 10 + this.safeTop(), bottom: 10 })
        .backgroundBlurStyle(BlurStyle.COMPONENT_THICK, this.blurOptions())
        .border({ width: { bottom: 1 }, color: this.c().line });

      Text(this.loginHint).fontSize(12).fontColor(this.c().accentInk).width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 8 }).backgroundColor(this.c().progress);

      Web({ src: this.loginUrl, controller: this.loginController })
        .javaScriptAccess(true).domStorageAccess(true).databaseAccess(true)
        .imageAccess(true).onlineImageAccess(true).multiWindowAccess(false)
        .fileAccess(false).mixedMode(MixedMode.Compatible)
        .zoomAccess(true)
        .onControllerAttached(() => {
          try {
            webview.WebCookieManager.putAcceptCookieEnabled(true);
            webview.WebCookieManager.putAcceptThirdPartyCookieEnabled(true);
            if (this.loginUserAgent) {
              this.loginController.setCustomUserAgent(this.loginUserAgent);
            }
          } catch (_) {}
        })
        .onPageEnd((event) => {
          if (event && event.url) {
            this.recordLoginUrl(event.url);
            const opt = findAccountOption(this.loginKey);
            if (opt && opt.needsGuestBaseline && !this.loginBaselineCaptured && event.url !== 'about:blank') {
              this.loginBaselineCaptured = true;
              setTimeout(() => {
                if (this.loginOpen && this.loginKey === opt.key) {
                  this.samplePlatformCookie(opt, false).then((base: string) => {
                    this.loginGuestBaseline = base;
                  }).catch(() => {});
                }
              }, 2000);
            }
          }
        })
        .onLoadIntercept((event) => {
          if (!event) return true;
          const address = event.data.getRequestUrl();
          return address !== 'about:blank' && !/^https?:\/\//i.test(address);
        })
        .layoutWeight(1).width('100%')
    }.width('100%').height('100%').backgroundColor(this.c().surface)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }

  @Builder authorizationPromptModal() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#80000000');
      Column({ space: 16 }) {
        Text(this.optionalBiliLogin ? '是否授权哔哩哔哩？' : '该链接需用户授权').fontSize(19).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
        Text(`确认后将打开 ${this.authTargetLabel} 官方登录页面，完成登录后自动保存授权会话。`)
          .fontSize(14).fontColor(this.c().muted).lineHeight(20);
        Row({ space: 12 }) {
          Button(this.optionalBiliLogin ? '游客解析' : '取消').layoutWeight(1).height(44)
            .attributeModifier(new ControlSurface(this.c().surfaceAlt, this.c())).fontColor(this.c().ink)
            .onClick(() => {
            const guest = this.optionalBiliLogin && this.resumeAuthInput === this.input;
            const autoDownload = this.resumeShareDownload;
            this.resumeShareDownload = false;
            this.resumeAuthInput = '';
            this.closeModal('authPrompt');
            if (guest) {
              this.guestBiliInput = this.input;
              this.preview(autoDownload);
            }
          });
          Button('确认').layoutWeight(1).height(44).attributeModifier(new ControlSurface(this.c().accent, this.c())).fontColor(this.c().onSolid)
            .onClick(() => { this.confirmPlatformAuthorization(); });
        }.width('100%');
      }.alignItems(HorizontalAlign.Start).padding(22).width('88%').constraintSize({ maxWidth: 420 })
        .dialogPanel(this.c());
    }.width('100%').height('100%')
  }

  @Builder announcementModal() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#80000000');
      Column({ space: 16 }) {
        Text(this.announcementTitle).fontSize(19).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
        Scroll() {
          Text(this.announcementBody).fontSize(14).fontColor(this.c().ink).lineHeight(21).width('100%');
        }.constraintSize({ maxHeight: 320 }).width('100%');
        Button('确认').height(44).width('100%').attributeModifier(new ControlSurface(this.c().accent, this.c())).fontColor(this.c().onSolid)
          .onClick(() => { this.confirmAnnouncement(); });
      }.alignItems(HorizontalAlign.Start).padding(22).width('88%').constraintSize({ maxWidth: 440 })
        .dialogPanel(this.c());
    }.width('100%').height('100%')
  }

  @Builder qqWelcomeModal() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#80000000')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onClick(() => { this.dismissQqWelcome(); });
      Column({ space: 14 }) {
        Row({ space: 8 }) {
          Text('欢迎使用 FlowGet').fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.c().ink).layoutWeight(1);
          Text('官方交流群')
            .fontSize(11).fontWeight(FontWeight.Medium).fontColor(this.c().accentInk)
            .padding({ left: 9, right: 9, top: 3, bottom: 3 })
            .backgroundColor(this.c().progress).borderRadius(999);
        }.width('100%');
        Text('欢迎加入 FlowGet 官方内测交流 QQ 群！群内第一时间同步最新邀请测试版本、解答使用问题并收集功能建议。')
          .fontSize(13).fontColor(this.c().muted).lineHeight(20);
        Column({ space: 4 }) {
          Text('官方交流 QQ 群号').fontSize(11).fontColor(this.c().muted);
          Text('1140143559').fontSize(22).fontWeight(FontWeight.Bold).fontColor(this.c().accent).letterSpacing(1);
        }.alignItems(HorizontalAlign.Center).padding(14).width('100%')
          .backgroundColor(this.c().surfaceAlt).borderRadius(T.radiusSm)
          .border({ width: 1, color: this.c().cardBorder });
        Row({ space: 12 }) {
          LiquidButton({
            label: '我知道了',
            bgColor: this.c().surfaceAlt,
            fgColor: this.c().ink,
            rimColor: this.c().cardBorder,
            shadowColor: this.c().cardShadow,
            primary: false,
            btnHeight: 44,
            btnRadius: T.radiusSm,
            fontSize: 14,
            btnWidth: '100%',
            onTap: () => { this.dismissQqWelcome(); }
          }).layoutWeight(1);
          LiquidButton({
            label: '复制群号',
            bgColor: this.c().accent,
            fgColor: this.c().onSolid,
            rimColor: this.c().cardBorder,
            shadowColor: this.c().accentShadow,
            primary: true,
            alwaysGlow: true,
            btnHeight: 44,
            btnRadius: T.radiusSm,
            fontSize: 14,
            btnWidth: '100%',
            onTap: () => { this.copyQqWelcomeAndClose(); }
          }).layoutWeight(2);
        }.width('100%');
      }.alignItems(HorizontalAlign.Start).padding(22).width('88%').constraintSize({ maxWidth: 420 })
        .dialogPanel(this.c());
    }.width('100%').height('100%')
  }

  @Builder contactModal() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#77000000')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onClick(() => { this.closeModal('contact'); });
      Column({ space: 14 }) {
        Text('联系作者').fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
        Text('反馈问题、提交建议或参与测试交流：').fontSize(12).fontColor(this.c().muted);

        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text('官方交流 QQ 群').fontSize(11).fontColor(this.c().muted);
            Text('1140143559').fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.c().accent);
          }.alignItems(HorizontalAlign.Start).layoutWeight(1);
          Button('复制').fontSize(12).height(32).borderRadius(8)
            .attributeModifier(new ControlSurface(this.c().surfaceAlt, this.c())).fontColor(this.c().accentInk)
            .onClick(() => { this.copyContact('1140143559', '官方交流 QQ 群'); });
        }.width('100%').padding(12).backgroundColor(this.c().background).borderRadius(T.radiusSm)
          .border({ width: 1, color: this.c().line });

        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text('邮箱').fontSize(11).fontColor(this.c().muted);
            Text('ygq8@outlook.com').fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.c().ink);
          }.alignItems(HorizontalAlign.Start).layoutWeight(1);
          Button('复制').fontSize(12).height(32).borderRadius(8)
            .attributeModifier(new ControlSurface(this.c().surfaceAlt, this.c())).fontColor(this.c().accentInk)
            .onClick(() => { this.copyContact('ygq8@outlook.com', '邮箱'); });
        }.width('100%').padding(12).backgroundColor(this.c().background).borderRadius(T.radiusSm)
          .border({ width: 1, color: this.c().line });

        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text('QQ').fontSize(11).fontColor(this.c().muted);
            Text('2710920337').fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.c().ink);
          }.alignItems(HorizontalAlign.Start).layoutWeight(1);
          Button('复制').fontSize(12).height(32).borderRadius(8)
            .attributeModifier(new ControlSurface(this.c().surfaceAlt, this.c())).fontColor(this.c().accentInk)
            .onClick(() => { this.copyContact('2710920337', 'QQ'); });
        }.width('100%').padding(12).backgroundColor(this.c().background).borderRadius(T.radiusSm)
          .border({ width: 1, color: this.c().line });

        LiquidButton({
          label: '关闭',
          bgColor: this.c().accent,
          fgColor: this.c().onSolid,
          rimColor: this.c().cardBorder,
          shadowColor: this.c().accentShadow,
          primary: true,
          btnHeight: 42,
          btnRadius: T.radiusSm,
          fontSize: 14,
          btnWidth: '100%',
          onTap: () => { this.closeModal('contact'); }
        });
      }.alignItems(HorizontalAlign.Start).padding(22).width('88%').constraintSize({ maxWidth: 400 })
        .dialogPanel(this.c());
    }.width('100%').height('100%')
  }

  @Builder requiredUpdatePage() {
    Scroll() {
      Column({ space: 16 }) {
        Text('更新 FlowGet 后继续使用').fontSize(24).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
        Text('当前版本 ' + this.displayVersion + ' · 可更新至 ' + this.updateLatestName)
          .fontSize(14).fontColor(this.c().muted);
        if (this.updateNotes) {
          Text(this.updateNotes).fontSize(14).fontColor(this.c().ink);
        }
        if (this.updateCheckHint) {
          Text(this.updateCheckHint).fontSize(13).fontColor(this.c().muted);
        }
        Button('立即更新').width('100%').height(46).attributeModifier(new ControlSurface(this.c().primaryBtn, this.c())).fontColor(this.c().primaryBtnInk)
          .onClick(() => { this.jumpToUpdatePage(); });
        Button(this.updateChecking ? '正在检查…' : '重新检查版本').width('100%').height(42)
          .enabled(!this.updateChecking).attributeModifier(new ControlSurface(this.c().primaryBtn, this.c())).fontColor(this.c().primaryBtnInk)
          .onClick(() => { this.checkAppUpdate(true); });
      }.width('90%').constraintSize({ maxWidth: 520 }).padding(22)
        .backgroundColor(this.c().surface).borderRadius(T.radius);
    }.width('100%').height('100%').padding({ top: this.safeTop() + 20, bottom: this.safeBottom() + 20 });
  }

  @Builder updateModal() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#80000000')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onClick(() => { this.closeModal('update'); });
      Column({ space: 14 }) {
        Row({ space: 8 }) {
          Text('发现新版本').fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.c().ink).layoutWeight(1);
          Text(this.updateLatestName)
            .fontSize(11).fontWeight(FontWeight.Medium)
            .fontColor(this.c().accentInk)
            .padding({ left: 9, right: 9, top: 3, bottom: 3 })
            .backgroundColor(this.c().progress)
            .borderRadius(999);
        }.width('100%');
        Text('当前版本 ' + this.displayVersion + '，可前往更新页面获取新版。')
          .fontSize(12).fontColor(this.c().muted).lineHeight(18);
        Scroll() {
          Text(this.updateNotes || '包含功能优化与已知问题修复，提升解析与下载稳定性。')
            .fontSize(13).fontColor(this.c().ink).lineHeight(20).width('100%');
        }.width('100%').constraintSize({ maxHeight: 170 }).padding(12)
          .backgroundColor(this.c().surfaceAlt).borderRadius(T.radiusSm)
          .border({ width: 1, color: this.c().cardBorder })
          .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true });
        LiquidButton({
          label: '立即更新',
          bgColor: this.c().accent,
          fgColor: this.c().onSolid,
          rimColor: this.c().cardBorder,
          shadowColor: this.c().accentShadow,
          primary: true,
          alwaysGlow: true,
          btnHeight: 44,
          btnRadius: T.radiusSm,
          fontSize: 14,
          btnWidth: '100%',
          onTap: () => { this.jumpToUpdatePage(); }
        });
        Row({ space: 10 }) {
          LiquidButton({
            label: '三天内不提醒',
            bgColor: this.c().surfaceAlt,
            fgColor: this.c().controlMuted,
            rimColor: this.c().cardBorder,
            shadowColor: this.c().cardShadow,
            primary: false,
            btnHeight: 40,
            btnRadius: T.radiusSm,
            fontSize: 13,
            btnWidth: '100%',
            onTap: () => { this.snoozeUpdateModal(); }
          }).layoutWeight(1);
          LiquidButton({
            label: '关闭',
            bgColor: this.c().surfaceAlt,
            fgColor: this.c().ink,
            rimColor: this.c().cardBorder,
            shadowColor: this.c().cardShadow,
            primary: false,
            btnHeight: 40,
            btnRadius: T.radiusSm,
            fontSize: 13,
            btnWidth: '100%',
            onTap: () => { this.closeModal('update'); }
          }).layoutWeight(1);
        }.width('100%');
      }.alignItems(HorizontalAlign.Start).padding(22).width('88%').constraintSize({ maxWidth: 420 })
        .dialogPanel(this.c());
    }.width('100%').height('100%')
  }

  @Builder albumPermModal() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#80000000')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onClick(() => { this.dismissAlbumPermPrompt(); });
      Column({ space: 14 }) {
        Text('开启自动存入系统相册？').fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
        Text('检测到可存入相册的图片或视频。授权系统相册写入权限后，下载完成将自动保存到系统相册，并清理下载目录中的重复副本。')
          .fontSize(13).fontColor(this.c().muted).lineHeight(20);
        Column({ space: 6 }) {
          Text('• 点击「授权并开启」后将拉起系统相册写入权限请求。')
            .fontSize(12).fontColor(this.c().ink).lineHeight(18);
          Text('• 若保存失败或未授权，原文件仍安全保留在下载目录。')
            .fontSize(12).fontColor(this.c().ink).lineHeight(18);
          Text('• 可随时在「设置 → 自动存入系统相册」中关闭。')
            .fontSize(12).fontColor(this.c().ink).lineHeight(18);
        }.alignItems(HorizontalAlign.Start).padding(12).width('100%')
          .backgroundColor(this.c().surfaceAlt).borderRadius(T.radiusSm)
          .border({ width: 1, color: this.c().cardBorder });
        Row({ space: 12 }) {
          LiquidButton({
            label: '暂不开启',
            bgColor: this.c().surfaceAlt,
            fgColor: this.c().ink,
            rimColor: this.c().cardBorder,
            shadowColor: this.c().cardShadow,
            primary: false,
            btnHeight: 44,
            btnRadius: T.radiusSm,
            fontSize: 14,
            btnWidth: '100%',
            onTap: () => { this.dismissAlbumPermPrompt(); }
          }).layoutWeight(1);
          LiquidButton({
            label: '授权并开启',
            bgColor: this.c().accent,
            fgColor: this.c().onSolid,
            rimColor: this.c().cardBorder,
            shadowColor: this.c().accentShadow,
            primary: true,
            alwaysGlow: true,
            btnHeight: 44,
            btnRadius: T.radiusSm,
            fontSize: 14,
            btnWidth: '100%',
            onTap: () => { this.acceptAlbumPermPrompt(); }
          }).layoutWeight(2);
        }.width('100%');
      }.alignItems(HorizontalAlign.Start).padding(22).width('88%').constraintSize({ maxWidth: 420 })
        .dialogPanel(this.c());
    }.width('100%').height('100%')
  }

  @Builder clipPermModal() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#80000000')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onClick(() => { this.dismissClipboardPermPrompt(); });
      Column({ space: 14 }) {
        Text('开启剪贴板自动识别？').fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
        Text('解析成功！开启剪贴板权限后，复制抖音、小红书、夸克、UC 等分享链接切回 FlowGet 时，将自动识别并引导一键下载。')
          .fontSize(13).fontColor(this.c().muted).lineHeight(20);
        Column({ space: 6 }) {
          Text('• 仅在应用位于前台时检测分享链接，不上传剪贴板内容。')
            .fontSize(12).fontColor(this.c().ink).lineHeight(18);
          Text('• 可随时在「设置 → 剪贴板自动识别」中关闭。')
            .fontSize(12).fontColor(this.c().ink).lineHeight(18);
        }.alignItems(HorizontalAlign.Start).padding(12).width('100%')
          .backgroundColor(this.c().surfaceAlt).borderRadius(T.radiusSm)
          .border({ width: 1, color: this.c().cardBorder });
        Row({ space: 12 }) {
          LiquidButton({
            label: '暂不开启',
            bgColor: this.c().surfaceAlt,
            fgColor: this.c().ink,
            rimColor: this.c().cardBorder,
            shadowColor: this.c().cardShadow,
            primary: false,
            btnHeight: 44,
            btnRadius: T.radiusSm,
            fontSize: 14,
            btnWidth: '100%',
            onTap: () => { this.dismissClipboardPermPrompt(); }
          }).layoutWeight(1);
          LiquidButton({
            label: '同意并开启',
            bgColor: this.c().accent,
            fgColor: this.c().onSolid,
            rimColor: this.c().cardBorder,
            shadowColor: this.c().accentShadow,
            primary: true,
            alwaysGlow: true,
            btnHeight: 44,
            btnRadius: T.radiusSm,
            fontSize: 14,
            btnWidth: '100%',
            onTap: () => { this.acceptClipboardPermPrompt(); }
          }).layoutWeight(2);
        }.width('100%');
      }.alignItems(HorizontalAlign.Start).padding(22).width('88%').constraintSize({ maxWidth: 420 })
        .dialogPanel(this.c());
    }.width('100%').height('100%')
  }

  @Builder clipModal() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#66000000')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .onClick(() => { this.dismissClipboard(); });
      Column({ space: 14 }) {
        Text('检测到剪贴板中的下载链接').fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
        Row({ space: 8 }) {
          Text(`共 ${this.clipCount} 个链接`).fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.c().accent);
          ForEach(this.clipTags, (tag: string) => {
            Text(tag).fontSize(11).fontColor(this.c().accentInk)
              .padding({ left: 8, right: 8, top: 2, bottom: 2 })
              .backgroundColor(this.c().progress).borderRadius(999);
          }, (tag: string) => tag)
        }.width('100%');
        Text(this.clipText).fontSize(13).fontColor(this.c().muted).maxLines(4)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%').padding(12).backgroundColor(this.c().background).borderRadius(T.radiusSm);
        Row({ space: 12 }) {
          LiquidButton({
            label: '暂不下载',
            bgColor: this.c().surfaceAlt,
            fgColor: this.c().ink,
            rimColor: this.c().cardBorder,
            shadowColor: this.c().cardShadow,
            primary: false,
            btnHeight: 44,
            btnRadius: T.radiusSm,
            fontSize: 14,
            btnWidth: '100%',
            onTap: () => { this.dismissClipboard(); }
          }).layoutWeight(1);
          LiquidButton({
            label: '立即解析下载',
            bgColor: this.c().accent,
            fgColor: this.c().onSolid,
            rimColor: this.c().cardBorder,
            shadowColor: this.c().accentShadow,
            primary: true,
            btnHeight: 44,
            btnRadius: T.radiusSm,
            fontSize: 14,
            btnWidth: '100%',
            onTap: () => { this.acceptClipboard(); }
          }).layoutWeight(2);
        }.width('100%');
      }.alignItems(HorizontalAlign.Start).padding(22).width('88%').constraintSize({ maxWidth: 420 })
        .dialogPanel(this.c());
    }.width('100%').height('100%')
  }

  @Builder errorModal() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#90000000').onClick(() => { this.closeErrors(); });
      Column({ space: 14 }) {
        Text(this.errorHistory ? '错误日志' : '操作出现异常')
          .fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
        if (this.errorRows.length === 0) {
          Text('暂无错误记录').fontColor(this.c().muted).fontSize(14);
        } else {
          Scroll() {
            Column({ space: 8 }) {
              ForEach(this.errorRows, (row: ErrorRow) => {
                Column({ space: 6 }) {
                  Text(issueTitle(row.kind)).fontSize(15).fontWeight(FontWeight.Medium).fontColor(this.c().ink);
                  Text('错误码  ' + row.code).fontSize(16).fontWeight(FontWeight.Bold).fontColor(this.c().error)
                    .copyOption(CopyOptions.LocalDevice);
                  if (row.code === '1003500005') {
                    Text('请核对实况窗进度场景的测试授权范围。').fontSize(13).fontColor(this.c().ink);
                  }
                  Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Center }) {
                    Text(this.errorTime(row.at) + (row.count > 1 ? ' · ' + row.count + ' 次' : ''))
                      .fontSize(12).fontColor(this.c().muted);
                    Button(this.copiedCode === row.code ? '已复制' : '复制错误码').fontSize(12).height(32)
                      .fontColor(this.c().accent).attributeModifier(new ControlSurface(this.c().surface, this.c()))
                      .onClick(() => { this.copyErrorCode(row.code); });
                  }.width('100%');
                }.alignItems(HorizontalAlign.Start).width('100%').padding(12)
                  .backgroundColor(this.c().surfaceAlt).borderRadius(T.radiusSm);
              }, (row: ErrorRow) => row.kind + '-' + row.code + '-' + row.at + '-' + row.count);
            }.width('100%');
          }.width('100%').constraintSize({ maxHeight: '52%' }).edgeEffect(EdgeEffect.Spring);
        }
        if (this.copiedCode === 'failed') {
          Text('复制失败，可长按错误码复制').fontSize(12).fontColor(this.c().muted);
        }
        Row({ space: 10 }) {
          if (!this.errorHistory) {
            Button('查看日志').fontSize(14).height(42).layoutWeight(1).borderRadius(T.radiusSm)
              .attributeModifier(new ControlSurface(this.c().surfaceAlt, this.c())).fontColor(this.c().ink)
              .onClick(() => { this.showErrorHistory(); });
          } else if (this.errorRows.length > 0) {
            Button(this.confirmLogClear ? '确认清空' : '清空日志').fontSize(14).height(42).layoutWeight(1)
              .borderRadius(T.radiusSm).attributeModifier(new ControlSurface(this.c().errorBg, this.c())).fontColor(this.c().error)
              .onClick(() => {
                if (!this.confirmLogClear) { this.confirmLogClear = true; return; }
                appLog.clear();
                this.errorRows = [];
                this.confirmLogClear = false;
              });
          }
          Button(this.errorHistory ? '关闭' : '知道了').fontSize(14).height(42).layoutWeight(1)
            .borderRadius(T.radiusSm).attributeModifier(new ControlSurface(this.c().accent, this.c())).fontColor(this.c().onSolid)
            .onClick(() => { this.closeErrors(); });
        }.width('100%');
      }.alignItems(HorizontalAlign.Start).padding(20).width('90%').constraintSize({ maxWidth: 440 })
        .dialogPanel(this.c());
    }.width('100%').height('100%')
  }

  @Builder huaweiLoginConfirmModal() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor('#80000000')
        .onClick(() => { this.closeModal('hwLogin'); });
      Column({ space: 14 }) {
        Text('华为账号登录授权确认').fontSize(17).fontWeight(FontWeight.Bold).fontColor(this.c().ink);
        Text('即将拉起华为账号官方授权页面，申请以下信息：')
          .fontSize(13).fontColor(this.c().muted).lineHeight(19);
        Column({ space: 6 }) {
          Text('• 华为账号唯一标识（UnionID）：用于关联并合并你的下载历史记录，与旧版已同步数据完全兼容。')
            .fontSize(12).fontColor(this.c().ink).lineHeight(18);
          Text('• 华为账号头像与昵称：仅用于在设置页展示你的账号信息，不上传第三方服务器。')
            .fontSize(12).fontColor(this.c().ink).lineHeight(18);
          Text('• 登录期间按 UnionID 统计每日活跃与成功解析操作；不上传解析链接、文件名或下载内容。退出账号后停止上报。')
            .fontSize(12).fontColor(this.c().ink).lineHeight(18);
        }.alignItems(HorizontalAlign.Start).padding(12).width('100%')
          .backgroundColor(this.c().surfaceAlt).borderRadius(T.radiusSm)
          .border({ width: 1, color: this.c().cardBorder });
        Row({ space: 12 }) {
          LiquidButton({
            label: '取消',
            bgColor: this.c().surfaceAlt,
            fgColor: this.c().ink,
            rimColor: this.c().cardBorder,
            shadowColor: this.c().cardShadow,
            primary: false,
            btnHeight: 44,
            btnRadius: T.radiusSm,
            fontSize: 14,
            btnWidth: '100%',
            onTap: () => { this.closeModal('hwLogin'); }
          }).layoutWeight(1);
          LiquidButton({
            label: '确认授权并登录',
            bgColor: this.c().accent,
            fgColor: this.c().onSolid,
            rimColor: this.c().cardBorder,
            shadowColor: this.c().accentShadow,
            primary: true,
            disabled: this.busy,
            btnHeight: 44,
            btnRadius: T.radiusSm,
            fontSize: 14,
            btnWidth: '100%',
            onTap: () => { this.loginHuawei(); }
          }).layoutWeight(2);
        }.width('100%');
      }.alignItems(HorizontalAlign.Start).padding(22).width('88%').constraintSize({ maxWidth: 420 })
        .dialogPanel(this.c());
    }.width('100%').height('100%')
  }

  @Builder body() {
    Column() {
      if (this.featureServerBusy) {
        Text('服务器繁忙，其他功能可继续使用')
          .fontSize(12).fontColor(this.c().muted).width('100%')
          .padding({ left: 16, right: 16, top: 6, bottom: 6 })
          .backgroundColor(this.c().surfaceAlt);
      }
      if (this.notice) {
        Row({ space: 8 }) {
          Text(this.notice).fontSize(13)
            .fontColor(this.noticeError ? this.c().errorInk : this.c().accentInk).layoutWeight(1)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis });
          Text('关闭').fontSize(12).fontColor(this.c().controlMuted).padding({ left: 8, top: 4, bottom: 4 })
            .onClick(() => { this.notice = ''; });
        }.width('100%').padding({ left: 16, right: 16, top: 10, bottom: 10 })
          .backgroundColor(this.noticeError ? this.c().errorBg : this.c().progress)
          .backgroundBlurStyle(BlurStyle.Thin, this.blurOptions());
      }
      if (this.tab === 0) {
        Column() { this.home(); }.width('100%').layoutWeight(1).transition(this.tabContentTransition());
      } else if (this.tab === 1) {
        Column() { this.downloads(); }.width('100%').layoutWeight(1).transition(this.tabContentTransition());
      } else if (this.tab === 2) {
        Column() { this.downloads(); }.width('100%').layoutWeight(1).transition(this.tabContentTransition());
      } else if (this.tab === 3) {
        Column() { this.accounts(); }.width('100%').layoutWeight(1).transition(this.tabContentTransition());
      } else {
        Column() { this.settings(); }.width('100%').layoutWeight(1).transition(this.tabContentTransition());
      }
    }.layoutWeight(1).height('100%').padding({ top: this.safeTop() })
  }

  @Builder douyinProbe() {
    Web({ src: this.dySrc, controller: this.dyController })
      .javaScriptAccess(true)
      .domStorageAccess(true)
      .databaseAccess(true)
      .imageAccess(true)
      .onlineImageAccess(true)
      .mediaPlayGestureAccess(false)
      .fileAccess(false)
      .mixedMode(MixedMode.Compatible)
      .javaScriptOnDocumentStart(this.douyinScripts)
      .onControllerAttached(() => {
        try {
          webview.WebCookieManager.putAcceptCookieEnabled(true);
          webview.WebCookieManager.putAcceptThirdPartyCookieEnabled(true);
          this.syncDouyinCookiesToWebView();
        } catch (_) {}
      })
      .onPageBegin(() => {
        try { this.dyController.runJavaScript(DOUYIN_HOOK_JS); } catch (_) {}
      })
      .onPageEnd(() => {
        if (this.dyPollNow) this.dyPollNow();
      })
      .onLoadIntercept((event) => {
        if (!event) return true;
        const address = event.data.getRequestUrl();
        return !/^(?:https?:|about:|blob:|data:)/i.test(address);
      })
      .width('100%').height('100%').opacity(0).hitTestBehavior(HitTestMode.None)
  }

  @Builder
  cloudManager() {
    Column({ space: this.shortWindow ? 4 : 12 }) {
      Row({ space: 10 }) {
        Text(this.shortWindow ? this.cloudLabel + ' / ' + (this.cloudStack[this.cloudStack.length - 1]?.path || '根目录') : '网盘文件')
          .fontSize(this.shortWindow ? 15 : 22).fontWeight(FontWeight.Bold).fontColor(this.c().ink).layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Button('取消').height(36).fontSize(14).backgroundColor(this.c().surfaceAlt).fontColor(this.c().ink)
          .onClick(() => this.closeCloud(false))
      }.width('100%')
      if (!this.shortWindow) {
        Text(this.cloudLabel + '  /  ' + (this.cloudStack[this.cloudStack.length - 1]?.path || '根目录'))
          .width('100%').fontSize(14).fontColor(this.c().muted).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Row({ space: 8 }) {
        if (this.cloudStack.length > 1) {
          Button('上一级').fontSize(13).height(34).backgroundColor(this.c().surface).fontColor(this.c().accent)
            .enabled(!this.cloudLoading).onClick(() => this.browseCloud(this.cloudStack.slice(0, -1)))
        }
        Text(this.cloudRows.length + ' 项').layoutWeight(1).fontSize(13).fontColor(this.c().muted)
        Button(this.cloudAll() ? '取消本层全选' : '全选本层').fontSize(13).height(34)
          .backgroundColor(this.c().surface).fontColor(this.c().accent)
          .enabled(!this.cloudLoading && !this.cloudCovered() && this.cloudRows.length > 0)
          .onClick(() => this.toggleCloud(this.cloudRows, !this.cloudAll()))
      }.width('100%')
      if (this.cloudHint) {
        Text(this.cloudHint).fontSize(13).fontColor(this.c().error)
      }
      if (this.cloudLoading || !this.cloudRows.length) {
        Text(this.cloudLoading ? '正在读取目录…' : '此文件夹为空').layoutWeight(1).fontColor(this.c().muted)
      } else {
        List() {
          ForEach(this.cloudRows.slice(this.cloudPage * 80, this.cloudPage * 80 + 80), (row: CloudNode) => {
            ListItem() {
              Row({ space: 6 }) {
                Checkbox().select(this.cloudChecked(row)).selectedColor(this.c().accent).unselectedColor(this.c().muted)
                  .enabled(!this.cloudCovered()).accessibilityText('选择 ' + row.name)
                  .onChange((value: boolean) => {
                    if (!this.cloudCovered() && value !== this.cloudChecked(row)) this.toggleCloud([row], value);
                  })
                Row({ space: 10 }) {
                  SymbolGlyph(row.directory ? $r('sys.symbol.folder') : $r('sys.symbol.doc'))
                    .fontSize(22).fontColor([row.directory ? this.c().accent : this.c().muted])
                  Text(row.name).layoutWeight(1).fontSize(15).fontColor(this.c().ink)
                    .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (row.directory) {
                    if (this.cloudChosen.some((item: CloudNode) => item.ancestors.includes(row.fileId))) {
                      Text('部分已选').fontSize(11).fontColor(this.c().accent)
                    }
                    Text('›').fontSize(23).fontColor(this.c().muted)
                  }
                }.layoutWeight(1).constraintSize({ minHeight: 56 }).padding({ top: 8, bottom: 8 })
                  .onClick(() => {
                    if (row.directory) this.browseCloud(this.cloudStack.concat([row]));
                    else if (!this.cloudCovered()) this.toggleCloud([row], !this.cloudChecked(row));
                  })
              }.width('100%')
            }
          }, (row: CloudNode) => row.fileId)
        }.width('100%').layoutWeight(1).padding({ left: 6, right: 14 })
          .divider({ strokeWidth: 0.5, color: this.c().line, startMargin: 44 })
          .borderRadius(18).attributeModifier(new PanelSurface(this.c(), true))
      }
      if (this.cloudRows.length > 80 && !this.cloudLoading) {
        Row({ space: 14 }) {
          Button('上一页').height(32).fontSize(13).enabled(this.cloudPage > 0).onClick(() => { this.cloudPage--; })
          Text((this.cloudPage + 1) + ' / ' + Math.ceil(this.cloudRows.length / 80)).fontColor(this.c().muted)
          Button('下一页').height(32).fontSize(13).enabled((this.cloudPage + 1) * 80 < this.cloudRows.length)
            .onClick(() => { this.cloudPage++; })
        }
      }
      if (!this.shortWindow || this.cloudCovered()) {
        Text(this.cloudCovered() ? '已选中上级文件夹，返回上级取消后可单独选择' : '点文件夹进入，勾选可下载整个目录。子目录文件保留在下载目录。')
        .fontSize(12).fontColor(this.c().muted).width('100%')
      }
      Button((this.inputCount > 1 ? '开始解析（' : '开始解析并下载（') + this.cloudChosen.length + ' 项）').width('100%').height(46)
        .attributeModifier(new ControlSurface(this.c().primaryBtn, this.c())).fontColor(this.c().primaryBtnInk)
        .enabled(!this.cloudLoading && this.cloudChosen.length > 0).onClick(() => this.closeCloud(true))
    }.width('100%').height('100%').padding({ left: 16, right: 16, top: this.safeTop() + (this.shortWindow ? 2 : 12),
      bottom: this.safeBottom() + (this.shortWindow ? 2 : 12) })
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 两处光源只覆盖窗口顶部。透明端与底色衔接，避免混合不同透明度时出现横向亮带。
      Stack({ alignContent: Alignment.TopStart }) {
        Column()
          .width('100%').height('100%')
          .radialGradient({
            center: [this.wide ? '25%' : '16%', 0],
            radius: this.wide ? 340 : 260,
            colors: [[this.c().skyGlow, 0], [this.c().background, 1]]
          })
          .scale({ x: this.wide ? 1.75 : 1.1, y: 1, centerX: this.wide ? '25%' : '16%', centerY: 0 })
        Column()
          .width('100%').height('100%')
          .radialGradient({
            center: ['94%', 0],
            radius: this.wide ? 280 : 190,
            colors: [[this.c().sideGlow, 0], [transparentTint(this.c().sideGlow), 1]]
          })
          .scale({ x: this.wide ? 1.9 : 1.2, y: 1, centerX: '94%', centerY: 0 })
      }
      .width('100%').height(this.wide ? 340 : 260)
      .clip(true)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])
      .hitTestBehavior(HitTestMode.None)
      if (this.updateRequired) {
        this.requiredUpdatePage();
      } else {
        if (this.cloudLabel) {
          this.cloudManager();
        } else if (this.portrait) {
          if (canIUse('SystemCapability.UIDesign.HDSComponent.Core')) {
            this.portraitTabs();
          } else {
            this.legacyPortraitTabs();
          }
        } else {
          Flex({ direction: this.wide ? FlexDirection.Row : FlexDirection.Column }) {
            if (this.wide) { this.nav(); }
            this.body();
            if (!this.wide) { this.nav(); }
          }.width('100%').height('100%')
        }
        if (this.dyActive) { this.douyinProbe(); }
        if (this.clipOpen) { this.clipModal(); }
        if (this.clipPermOpen) { this.clipPermModal(); }
        if (this.albumPermOpen) { this.albumPermModal(); }
        if (this.hwLoginConfirmOpen) { this.huaweiLoginConfirmModal(); }
        if (this.authPromptOpen) { this.authorizationPromptModal(); }
        if (this.announcementOpen) { this.announcementModal(); }
        if (this.loginOpen) { this.loginSheet(); }
        if (this.contactOpen) { this.contactModal(); }
        if (this.qqWelcomeOpen) { this.qqWelcomeModal(); }
        if (this.updateOpen) { this.updateModal(); }
        if (this.errorOpen) { this.errorModal(); }
      }
    }.width('100%').height('100%').backgroundColor(this.c().background)
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        this.shortWindow = Number(newArea.height) < 500;
        const wide = Number(newArea.width) >= 720;
        if (this.wide !== wide) {
          this.wide = wide;
        }
      })
  }
}
