import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { liveViewManager } from '@kit.LiveViewKit';
import { notificationManager } from '@kit.NotificationKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { DownloadTask } from '../core/Models';
import { Issue } from '../core/ErrorJournal';
import { appLog } from './AppLog';
import { AggregateState, DownloadProgress, formatBytes, ProgressThrottle } from '../core/DownloadProgress';

const LIVE_VIEW_ID: number = 202601;
const NOTIFY_PROGRESS_ID: number = 202602;
const NOTIFY_DONE_ID: number = 202603;
const NOTIFY_FILE_BASE_ID: number = 202610;
const PREF_NAME: string = 'flowget_live_progress';
// 暂停应用自建实况窗，等待在华为调测设备上验证权益。
export const DOWNLOAD_LIVE_VIEW_ENABLED: boolean = false;

function liveError(code: number): string {
  switch (code) {
    case 401: return '系统拒绝了实况窗参数（401）';
    case 1003500004: return '系统实况窗未开启（1003500004）';
    case 1003500005: return '系统未认可本次实况窗权益（1003500005），请核对 PROGRESS 测试授权范围';
    case 1003500007: return '无法连接实况窗服务器（1003500007）';
    case 1003500008: return '系统限制实况窗刷新频率（1003500008）';
    case 1003500009: return '系统中没有这张实况窗（1003500009）';
    case 1003500010: return '实况窗已结束（1003500010）';
    default: return `实况窗调用失败（${code}）`;
  }
}

function baseFileName(relativePath: string): string {
  const idx = relativePath.lastIndexOf('/');
  const name = idx >= 0 ? relativePath.substring(idx + 1) : relativePath;
  return name || '下载文件';
}

function downloadTemplate(state: AggregateState): notificationManager.NotificationTemplate {
  const data: Record<string, Object> = {
    'title': state.title,
    'fileName': state.detail,
    'progressValue': state.percent,
    'progressMaxValue': 100,
    'isProgressIndeterminate': state.indeterminate
  };
  return { name: 'downloadTemplate', data: data };
}

// 一轮下载只发布一个应用实况窗。RCP 长时任务还需独立维护系统分配的通知 ID。
export class LiveProgress {
  private allowLiveView: boolean;
  private context: common.UIAbilityContext;
  private pref: preferences.Preferences | undefined = undefined;
  private enabled: boolean = true;
  private transferCard: backgroundTaskManager.ContinuousTaskNotification | undefined = undefined;
  private transferBlocked: boolean = false;
  private transferListening: boolean = false;
  private transferThrottle = new ProgressThrottle();
  private liveThrottle = new ProgressThrottle();
  private fallbackThrottle = new ProgressThrottle();
  private progress = new DownloadProgress();
  private readBytes: (id: string) => number;
  private pending: AggregateState | undefined = undefined;
  private publishing: Promise<void> | undefined = undefined;
  private transferWarning: string = '';
  private onTransferCancel = (info: backgroundTaskManager.ContinuousTaskCancelInfo): void => {
    if (this.transferCard && this.transferCard.continuousTaskId === info.id) {
      this.transferCard = undefined;
      this.transferBlocked = true;
      this.transferWarning = '系统已停止后台进度通知';
    }
  };
  private liveSupported: boolean = false;
  private liveWarning: string = '';
  private lastLiveResult: string = '';
  private simpleCapsule: boolean = false;
  private retryLiveAt: number = 0;
  private liveEntitlementDenied: boolean = false;
  private liveViewRunning: boolean = false;
  private liveSequence: number = 0;
  private notifyAsked: boolean = false;
  private notifyAuthorized: boolean = false;
  private slotReady: boolean = false;
  private lastNotifyError: string = '';
  private templateChecked: boolean = false;
  private templateSupported: boolean = false;
  private notifyShowing: boolean = false;
  private fileDoneSeq: number = 0;
  private batchDoneCount: number = 0;
  private batchDoneLatestName: string = '';
  private batchDoneLatestSize: number = 0;
  private batchDoneTimer: number = -1;
  private clickAgent: WantAgent | undefined = undefined;
  private filesClickAgent: WantAgent | undefined = undefined;

  constructor(context: common.UIAbilityContext, readBytes: (id: string) => number,
    allowLiveView: boolean = DOWNLOAD_LIVE_VIEW_ENABLED) {
    this.readBytes = readBytes;
    this.context = context;
    this.allowLiveView = allowLiveView;
  }

  async initialize(): Promise<void> {
    try {
      this.pref = await preferences.getPreferences(this.context, PREF_NAME);
      const saved = await this.pref.get('enabled', true);
      this.enabled = typeof saved === 'boolean' ? saved : true;
    } catch (_) {
      this.enabled = true;
    }
    try {
      this.liveSupported = this.allowLiveView && canIUse('SystemCapability.LiveView.LiveViewService');
    } catch (_) {
      this.liveSupported = false;
    }
    try {
      this.notifyAuthorized = await notificationManager.isNotificationEnabled();
    } catch (_) {
      this.notifyAuthorized = false;
    }
  }

  isEnabled(): boolean {
    return this.enabled;
  }

  statusText(): string {
    if (!this.enabled) return '已关闭';
    const channel = this.liveViewRunning ? '实况窗已提交' :
      (this.transferCard ? '系统下载进度' : (this.notifyShowing ? '通知栏进度' : '等待下载'));
    const warning = this.allowLiveView ?
      (this.liveWarning || (!this.liveSupported ? '设备未声明实况窗能力' : this.lastLiveResult)) : '';
    const permission = this.notifyAuthorized ? '' : '请在系统设置中允许通知';
    return [channel, warning, this.transferWarning, this.lastNotifyError || permission]
      .filter((part: string) => part.length > 0).join(' · ');
  }

  // 只记录接口阶段和结果。不得把文件名、链接、WantAgent 或系统返回的原始消息写入日志。
  private recordLiveResult(result: string): void {
    if (result === this.lastLiveResult) return;
    this.lastLiveResult = result;
    hilog.info(0x0000, 'FlowGetLive', '%{public}s', result);
  }

  async checkLiveView(): Promise<string> {
    if (!this.allowLiveView) return '实况窗暂未开放';
    if (!this.enabled) return '请先开启应用内的实况窗与完成通知';
    if (!this.liveSupported) return '设备未声明实况窗能力';
    try {
      if (!await liveViewManager.isLiveViewEnabled()) {
        return '系统实况窗未开启，请在系统通知设置中检查 FlowGet 的实况窗开关';
      }
      if (!this.liveViewRunning) {
        return this.lastLiveResult ? '实况窗开关已开 · ' + this.lastLiveResult :
          '实况窗开关已开，需在实际下载时确认进度场景权益';
      }
      const view = await liveViewManager.getActiveLiveView(LIVE_VIEW_ID);
      const present = view.liveViewData.capsule?.status === 1;
      return present ? '系统记录的胶囊状态为显示中，请切到桌面查看' : '实况窗已创建，但系统未返回活动胶囊';
    } catch (e) {
      appLog.report(Issue.LiveCheck, e as Object);
      return liveError((e as BusinessError).code);
    }
  }

  private resetLiveRetry(): void {
    this.liveWarning = '';
    this.retryLiveAt = 0;
  }

  async setEnabled(on: boolean): Promise<void> {
    this.enabled = on;
    this.liveEntitlementDenied = false;
    this.resetLiveRetry();
    if (this.pref) {
      try {
        await this.pref.put('enabled', on);
        await this.pref.flush();
      } catch (_) {}
    }
    if (on) {
      await this.ensureNotificationPermission(true);
    } else {
      await this.dismissAll();
    }
  }

  private async ensureWantAgent(targetTab: number = 1): Promise<WantAgent | undefined> {
    if (targetTab === 2 && this.filesClickAgent) return this.filesClickAgent;
    if (targetTab !== 2 && this.clickAgent) return this.clickAgent;
    try {
      const params: Record<string, Object> = { 'targetTab': targetTab };
      const info: wantAgent.WantAgentInfo = {
        wants: [
          {
            bundleName: this.context.abilityInfo.bundleName,
            abilityName: 'EntryAbility',
            parameters: params
          }
        ],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: targetTab,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent = await wantAgent.getWantAgent(info);
      if (targetTab === 2) this.filesClickAgent = agent;
      else this.clickAgent = agent;
      return agent;
    } catch (_) {
      return undefined;
    }
  }

  async refreshPermissionState(): Promise<void> {
    if (!this.liveViewRunning && this.retryLiveAt !== Number.MAX_SAFE_INTEGER) this.resetLiveRetry();
    try {
      this.notifyAuthorized = await notificationManager.isNotificationEnabled();
      if (this.notifyAuthorized) {
        this.lastNotifyError = '';
        await this.ensureSlots();
      }
    } catch (_) {}
  }

  async openSystemNotificationSettings(): Promise<string> {
    try {
      await notificationManager.openNotificationSettings(this.context);
      return '已打开系统通知设置，请开启「允许通知」与「横幅」';
    } catch (e) {
      const err = e as BusinessError;
      appLog.report(Issue.Permission, err);
      return `无法打开系统通知设置(${err && err.code !== undefined ? err.code : 0})，请手动前往系统设置 → 通知和状态栏 → FlowGet`;
    }
  }

  private async ensureSlots(): Promise<void> {
    if (this.slotReady) return;
    try { await notificationManager.addSlot(notificationManager.SlotType.SOCIAL_COMMUNICATION); } catch (_) {}
    try { await notificationManager.addSlot(notificationManager.SlotType.SERVICE_INFORMATION); } catch (_) {}
    this.slotReady = true;
  }

  private async ensureNotificationPermission(forcePrompt: boolean = false): Promise<boolean> {
    try {
      const ok = await notificationManager.isNotificationEnabled();
      this.notifyAuthorized = ok;
      if (ok) {
        this.lastNotifyError = '';
        await this.ensureSlots();
        return true;
      }
      if (this.notifyAsked && !forcePrompt) return false;
      this.notifyAsked = true;
      await notificationManager.requestEnableNotification(this.context);
      const granted = await notificationManager.isNotificationEnabled();
      this.notifyAuthorized = granted;
      if (granted) {
        this.lastNotifyError = '';
        await this.ensureSlots();
      } else {
        this.lastNotifyError = '系统通知未开启';
      }
      return granted;
    } catch (e) {
      const err = e as BusinessError;
      const code = err && err.code !== undefined ? err.code : 0;
      if (code === 1600004) {
        this.lastNotifyError = '通知权限已被拒绝，请到系统「设置 → 通知和状态栏 → FlowGet」开启允许通知与横幅';
      } else {
        appLog.report(Issue.Permission, err);
        this.lastNotifyError = `授权失败(${code}): ${err && err.message ? err.message : '未知错误'}`;
      }
      this.notifyAuthorized = false;
      return false;
    }
  }

  private buildCapsule(state: AggregateState, ending: boolean): liveViewManager.TextCapsule | liveViewManager.ProgressCapsule {
    const status = ending ? -1 : 1;
    if (this.simpleCapsule) {
      const minimal: liveViewManager.TextCapsule = {
        type: liveViewManager.CapsuleType.CAPSULE_TYPE_TEXT,
        status: status,
        title: state.badge.endsWith('%') ? '下载 ' + state.badge : state.capsule
      };
      return minimal;
    }
    if (!ending && !state.indeterminate && state.badge.endsWith('%')) {
      const progress: liveViewManager.ProgressCapsule = {
        type: liveViewManager.CapsuleType.CAPSULE_TYPE_PROGRESS,
        status: status,
        icon: 'live_capsule.png',
        backgroundColor: '#FF1C263B',
        max: 100,
        progress: state.percent,
        indeterminate: true, // SDK 此处的 true 表示按百分比展示。
        content: '下载中'
      };
      return progress;
    }
    const text: liveViewManager.TextCapsule = {
      type: liveViewManager.CapsuleType.CAPSULE_TYPE_TEXT,
      status: status,
      icon: 'live_capsule.png',
      backgroundColor: state.allCompleted ? '#FF107751' : '#FF1C263B',
      title: state.capsule,
      isContentDisplayed: state.badge !== state.capsule
    };
    if (text.isContentDisplayed) text.content = state.badge;
    return text;
  }

  private async buildLiveViewPayload(state: AggregateState, ending: boolean): Promise<liveViewManager.LiveView> {
    const completed = ending && state.allCompleted;
    const agent = await this.ensureWantAgent(completed ? 2 : 1);
    const progressLayout: liveViewManager.ProgressLayout = {
      layoutType: state.indeterminate ? liveViewManager.LayoutType.LAYOUT_TYPE_DEFAULT :
        liveViewManager.LayoutType.LAYOUT_TYPE_PROGRESS,
      progress: state.percent,
      color: completed ? '#FF22B573' : '#FF4285F4',
      backgroundColor: '#334B83D9',
      indicatorType: liveViewManager.IndicatorType.INDICATOR_TYPE_UNDISPLAYED,
      lineType: liveViewManager.LineType.LINE_TYPE_THICK_SOLID_LINE,
      nodeIcons: ['live_node.png', 'live_node.png']
    };
    const capsule = this.buildCapsule(state, ending);
    const primary: liveViewManager.PrimaryData = {
      title: state.title,
      content: [{ text: state.detail }],
      keepTime: completed ? 6 : 0
    };
    if (agent) primary.clickAction = agent;
    if (!this.simpleCapsule) {
      primary.extensionData = {
        type: liveViewManager.ExtensionType.EXTENSION_TYPE_CAPSULE_TEXT,
        text: completed ? '已完成' : state.badge
      };
      primary.layoutData = progressLayout;
    }
    const view: liveViewManager.LiveView = {
      id: LIVE_VIEW_ID,
      event: 'PROGRESS',
      sequence: ++this.liveSequence,
      isMute: true,
      liveViewData: { primary: primary, capsule: capsule }
    };
    if (!this.simpleCapsule && deviceInfo.sdkApiVersion >= 26) {
      if (deviceInfo.apiAvailable('26.0.0')) {
        view.subEvent = 'DOWNLOAD';
      }
    }
    return view;
  }

  private async tryUpdateLiveView(state: AggregateState): Promise<boolean> {
    const now = Date.now();
    if (!this.liveSupported || this.liveEntitlementDenied || now < this.retryLiveAt) return this.liveViewRunning;
    if (this.liveViewRunning && !this.liveThrottle.due(state, now, true)) return true;
    const phase = this.liveViewRunning ? '更新' : '创建';
    try {
      if (!this.liveViewRunning && !await liveViewManager.isLiveViewEnabled()) {
        this.recordLiveResult('系统实况窗未开启，请检查系统通知设置');
        this.liveWarning = '';
        this.retryLiveAt = now + 60000;
        return false;
      }
      const payload = await this.buildLiveViewPayload(state, false);
      if (!this.enabled) return false;
      const result = this.liveViewRunning ? await liveViewManager.updateLiveView(payload) :
        await liveViewManager.startLiveView(payload);
      this.liveViewRunning = true;
      this.liveThrottle.mark(state, now);
      this.liveWarning = '';
      if (result.resultCode !== 0) {
        appLog.report(result.resultCode === 4 ? Issue.Capsule :
          (phase === '创建' ? Issue.LiveStart : Issue.LiveUpdate), result.resultCode);
      }
      if (result.resultCode === 4 && !this.simpleCapsule) {
        this.simpleCapsule = true;
        this.liveThrottle.reset();
        this.retryLiveAt = now + 12000;
        this.recordLiveResult('系统未能显示胶囊（4），下次刷新将使用简版');
      } else if (result.resultCode !== 0) {
        this.recordLiveResult(`实况窗${phase}部分失败（${result.resultCode}）`);
      } else {
        this.recordLiveResult(this.simpleCapsule ? '最近一次简版实况窗提交成功' : '最近一次实况窗提交成功');
      }
      return true;
    } catch (e) {
      const code = (e as BusinessError).code;
      if (code === 1003500005) this.liveEntitlementDenied = true;
      this.recordLiveResult(phase + ' · ' + liveError(code));
      if (code !== 1003500006 && code !== 1003500011) {
        appLog.report(this.liveViewRunning ? Issue.LiveUpdate : Issue.LiveStart, code);
      }
      if (code === 401 && !this.simpleCapsule) {
        // 下一次轮询只重试一次基础模板，保留相同的业务场景、权益校验和实况窗 ID。
        this.simpleCapsule = true;
        this.retryLiveAt = now + 1000;
        this.liveThrottle.reset();
        return this.liveViewRunning;
      }
      if (code === 1003500008) {
        this.retryLiveAt = now + 12000;
        return this.liveViewRunning;
      }
      if (code === 1003500006 || code === 1003500011) {
        // 进程重建时系统可能仍保留上一张卡片，接续其版本号。
        try {
          const existing = await liveViewManager.getActiveLiveView(LIVE_VIEW_ID);
          if (existing.event === 'PROGRESS') {
            const seq = existing.sequence ?? 0;
            this.liveSequence = seq < 2147483647 ? seq : 0;
            this.liveViewRunning = true;
            this.liveThrottle.reset();
            this.retryLiveAt = now + 1000;
            return true;
          }
        } catch (_) {}
        appLog.report(this.liveViewRunning ? Issue.LiveUpdate : Issue.LiveStart, code);
      }
      if (code === 1003500009 || code === 1003500010) {
        this.liveViewRunning = false;
      } else if (this.liveViewRunning) {
        await this.stopLiveViewIfRunning(new AggregateState());
      }
      // 权益未开通、用户已划掉或参数错误时，本轮不反复创建。
      this.retryLiveAt = code === 401 || code === 1003500005 || code === 1003500009 || code === 1003500010 ?
        Number.MAX_SAFE_INTEGER : now + 60000;
      return false;
    }
  }

  private async stopLiveViewIfRunning(state: AggregateState): Promise<void> {
    if (!this.liveViewRunning) return;
    try {
      const payload = await this.buildLiveViewPayload(state, true);
      let result: liveViewManager.LiveViewResult;
      try {
        result = await liveViewManager.stopLiveView(payload);
      } catch (e) {
        if ((e as BusinessError).code !== 1003500008) throw e as Error;
        // 小文件可能在创建实况窗的同一秒完成。跨过限流窗口再结束一次。
        await new Promise<void>((resolve) => { setTimeout(resolve, 1100); });
        result = await liveViewManager.stopLiveView(payload);
      }
      if (result.resultCode !== 0) {
        appLog.report(Issue.LiveStop, result.resultCode);
        this.liveWarning = `实况窗结束异常（${result.resultCode}）`;
      }
    } catch (e) {
      appLog.report(Issue.LiveStop, e as Object);
      this.liveWarning = `实况窗结束失败（${(e as BusinessError).code}）`;
    } finally {
      this.liveViewRunning = false;
      this.liveThrottle.reset();
    }
  }

  private async publishFallbackNotification(state: AggregateState): Promise<void> {
    const now = Date.now();
    if (!this.fallbackThrottle.due(state, now, false)) return;
    if (!this.notifyAuthorized && (this.notifyAsked || !await this.ensureNotificationPermission())) return;
    await this.ensureSlots();
    if (!this.templateChecked) {
      this.templateChecked = true;
      try {
        this.templateSupported = await notificationManager.isSupportTemplate('downloadTemplate');
      } catch (_) {
        this.templateSupported = false;
      }
    }

    const agent = await this.ensureWantAgent();
    const req: notificationManager.NotificationRequest = {
      id: NOTIFY_PROGRESS_ID,
      notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
      isOngoing: true,
      isAlertOnce: true,
      wantAgent: agent,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title: state.title,
          text: state.detail,
          additionalText: state.badge
        }
      }
    };

    if (this.templateSupported) req.template = downloadTemplate(state);
    if (!this.enabled) return;

    try {
      await notificationManager.publish(req);
      this.notifyShowing = true;
      this.fallbackThrottle.mark(state, now);
      this.lastNotifyError = '';
    } catch (e) {
      const err = e as BusinessError;
      this.lastNotifyError = `进度通知失败(${err && err.code !== undefined ? err.code : 0})`;
      appLog.report(Issue.Notification, err);
    }
  }

  private async cancelFallback(): Promise<void> {
    if (!this.notifyShowing) return;
    this.notifyShowing = false;
    this.fallbackThrottle.reset();
    try { await notificationManager.cancel(NOTIFY_PROGRESS_ID); } catch (_) {}
  }

  private async publishCompletedBanner(title: string, text: string, notifyId: number): Promise<void> {
    try {
      if (!await this.ensureNotificationPermission(false)) return;
      const agent = await this.ensureWantAgent(2);
      if (!this.enabled) return;
      const req: notificationManager.NotificationRequest = {
        id: notifyId,
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        isAlertOnce: false,
        wantAgent: agent,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: title,
            text: text,
            additionalText: '100%'
          }
        }
      };
      await notificationManager.publish(req);
      this.lastNotifyError = '';
    } catch (e) {
      const err = e as BusinessError;
      this.lastNotifyError = `完成通知失败(${err && err.code !== undefined ? err.code : 0}): ${err && err.message ? err.message : ''}`;
      appLog.report(Issue.Banner, err);
    }
  }

  /** 同一时间窗的完成事件只展示一次，不重复发送整队汇总。 */
  notifyFileCompleted(relativePath: string, sizeBytes: number): void {
    if (!this.enabled) return;
    this.batchDoneCount++;
    this.batchDoneLatestName = baseFileName(relativePath);
    this.batchDoneLatestSize = sizeBytes;
    if (this.batchDoneTimer >= 0) return;
    this.batchDoneTimer = setTimeout(() => {
      this.batchDoneTimer = -1;
      const count = this.batchDoneCount;
      this.batchDoneCount = 0;
      if (!this.enabled || count === 0) return;
      const title = count > 1 ? `已下载完成 ${count} 个文件` : '已下载完成';
      const text = count > 1 ? '点击查看文件列表' :
        `${this.batchDoneLatestName}（${formatBytes(this.batchDoneLatestSize)}）`;
      this.publishCompletedBanner(title, text, NOTIFY_DONE_ID);
    }, 2000);
  }

  /** 在「设置」页主动测试通知授权与横幅弹出。 */
  async sendTestNotification(): Promise<string> {
    const granted = await this.ensureNotificationPermission(true);
    if (!granted) {
      return this.lastNotifyError || '未开启通知权限，请到系统设置 → 通知和状态栏 → FlowGet 开启允许通知与横幅';
    }
    try {
      const agent = await this.ensureWantAgent(2);
      const notifyId = NOTIFY_FILE_BASE_ID + (this.fileDoneSeq % 100);
      this.fileDoneSeq++;
      const req: notificationManager.NotificationRequest = {
        id: notifyId,
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        isAlertOnce: false,
        wantAgent: agent,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: '已下载完成（测试通知）',
            text: 'FlowGet 本地通知已正常工作，点击可直接查看文件列表。',
            additionalText: '100%'
          }
        }
      };
      await notificationManager.publish(req);
      this.lastNotifyError = '';
      return '测试通知已发送；若未弹出顶部横幅，请点「通知设置」打开「横幅」开关';
    } catch (e) {
      const err = e as BusinessError;
      const msg = `发送失败(${err && err.code !== undefined ? err.code : 0}): ${err && err.message ? err.message : '未知错误'}`;
      this.lastNotifyError = msg;
      appLog.report(Issue.Banner, err);
      return msg;
    }
  }

  // API 12+ 系统数据传输通知只能更新系统返回的 ID，不创建或操作下载任务。
  private async releaseTransferCard(): Promise<void> {
    if (this.transferListening) {
      try { backgroundTaskManager.off('continuousTaskCancel', this.onTransferCancel); } catch (_) {}
      this.transferListening = false;
    }
    this.transferThrottle.reset();
    if (!this.transferCard) return;
    this.transferCard = undefined;
    try { await backgroundTaskManager.stopBackgroundRunning(this.context); } catch (e) {
      appLog.report(Issue.Background, e as Object);
      this.transferWarning = '系统下载进度通知释放失败';
    }
  }

  private async updateTransferCard(state: AggregateState): Promise<boolean> {
    if (this.transferBlocked) return false;
    try {
      if (!this.transferCard) {
        const agent = await this.ensureWantAgent();
        if (!agent || !this.enabled) return false;
        this.transferCard = await backgroundTaskManager.startBackgroundRunning(this.context, ['dataTransfer'], agent);
        if (!this.enabled) {
          await this.releaseTransferCard();
          return false;
        }
        try {
          backgroundTaskManager.on('continuousTaskCancel', this.onTransferCancel);
          this.transferListening = true;
        } catch (_) { /* The next publish also detects a revoked card. */ }
      }
      const now = Date.now();
      if (!this.transferThrottle.due(state, now, false, true)) return true;
      const request: notificationManager.NotificationRequest = {
        id: this.transferCard.notificationId,
        notificationSlotType: notificationManager.SlotType.LIVE_VIEW,
        isAlertOnce: true,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW,
          systemLiveView: { typeCode: 8, title: state.title, text: state.detail }
        },
        template: downloadTemplate(state)
      };
      await notificationManager.publish(request);
      this.transferThrottle.mark(state, now);
      return true;
    } catch (e) {
      this.transferBlocked = true;
      appLog.report(Issue.Background, e as Object);
      this.transferWarning = '系统后台进度不可用，已降级（' + (e as BusinessError).code + '）';
      await this.releaseTransferCard();
      return false;
    }
  }

  // 在任务锁内只读取快照。系统调用串行执行，慢调用期间合并中间帧。
  sync(tasks: DownloadTask[]): void {
    if (!this.enabled) return;
    const state = this.progress.snapshot(tasks, this.readBytes);
    if (!state.active && state.totalCount === 0 && !this.liveViewRunning && !this.transferListening &&
      !this.transferCard && !this.notifyShowing && !this.publishing) return;
    if (!state.active && this.pending && !this.pending.active && !state.allCompleted) return;
    this.pending = state;
    if (!this.publishing) this.publishing = this.publishPending();
  }

  private async publishPending(): Promise<void> {
    try {
      while (this.enabled && this.pending) {
        const state = this.pending;
        this.pending = undefined;
        await this.publishState(state);
      }
    } catch (e) {
      appLog.report(Issue.Notification, e as Object);
      this.lastNotifyError = `进度更新异常（${(e as BusinessError).code}）`;
    } finally {
      this.publishing = undefined;
    }
  }

  private async publishState(state: AggregateState): Promise<void> {
    if (!state.needsTransfer) {
      this.transferBlocked = false;
      this.transferWarning = '';
      await this.releaseTransferCard();
    }
    if (!state.active) {
      this.resetLiveRetry();
      await this.stopLiveViewIfRunning(state);
      this.simpleCapsule = false;
      await this.cancelFallback();
      return;
    }
    // dataTransfer 需要更新系统指定的通知，不能用应用自己的实况窗 ID 替代。
    const transfer = state.needsTransfer && await this.updateTransferCard(state);
    if (!this.enabled) return;
    const live = await this.tryUpdateLiveView(state);
    if (transfer || live) {
      await this.cancelFallback();
    } else if (this.enabled) {
      await this.publishFallbackNotification(state);
    }
  }

  private async dismissAll(): Promise<void> {
    this.pending = undefined;
    this.progress.reset();
    if (this.batchDoneTimer >= 0) clearTimeout(this.batchDoneTimer);
    this.batchDoneTimer = -1;
    this.batchDoneCount = 0;
    if (this.publishing) await this.publishing;
    this.transferBlocked = false;
    this.transferWarning = '';
    await this.releaseTransferCard();
    await this.stopLiveViewIfRunning(new AggregateState());
    this.simpleCapsule = false;
    await this.cancelFallback();
  }
}
