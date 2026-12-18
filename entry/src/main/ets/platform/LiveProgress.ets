import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { liveViewManager } from '@kit.LiveViewKit';
import { notificationManager } from '@kit.NotificationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { DownloadTask, TaskState, isLive } from '../core/Models';

const LIVE_VIEW_ID: number = 202601;
const NOTIFY_PROGRESS_ID: number = 202602;
const NOTIFY_DONE_ID: number = 202603;
const NOTIFY_FILE_BASE_ID: number = 202610;
const PREF_NAME: string = 'flowget_live_progress';

function formatBytes(bytes: number): string {
  if (bytes < 0) return '大小未知';
  if (bytes < 1024) return bytes.toString() + ' B';
  if (bytes < 1048576) return (bytes / 1024).toFixed(1) + ' KB';
  if (bytes < 1073741824) return (bytes / 1048576).toFixed(1) + ' MB';
  return (bytes / 1073741824).toFixed(2) + ' GB';
}

class AggregateState {
  active: boolean = false;
  allCompleted: boolean = false;
  title: string = '';
  detail: string = '';
  percent: number = 0;
  indeterminate: boolean = false;
  completedCount: number = 0;
  totalCount: number = 0;
}

function baseFileName(relativePath: string): string {
  const idx = relativePath.lastIndexOf('/');
  const name = idx >= 0 ? relativePath.substring(idx + 1) : relativePath;
  return name || '下载文件';
}

function formatSpeed(bps: number): string {
  if (bps < 1024) return bps.toString() + ' B/s';
  if (bps < 1048576) return (bps / 1024).toFixed(1) + ' KB/s';
  return (bps / 1048576).toFixed(1) + ' MB/s';
}

function computeAggregate(tasks: DownloadTask[], totalSpeedBps: number): AggregateState {
  const out = new AggregateState();
  let running = 0;
  let pending = 0;
  let completed = 0;
  let paused = 0;
  let failed = 0;
  let knownReceived = 0;
  let knownTotal = 0;
  let activeSample: DownloadTask | undefined = undefined;

  for (const t of tasks) {
    if (isLive(t.status)) {
      running++;
      if (!activeSample) activeSample = t;
    } else if (t.status === TaskState.Pending) {
      pending++;
      if (!activeSample) activeSample = t;
    } else if (t.status === TaskState.Completed) {
      completed++;
    } else if (t.status === TaskState.Paused) {
      paused++;
    } else if (t.status === TaskState.Failed) {
      failed++;
    }
    if (t.status !== TaskState.Failed && t.total > 0) {
      knownTotal += t.total;
      knownReceived += t.status === TaskState.Completed ? t.total : Math.min(t.total, Math.max(0, t.received));
    }
  }

  const workingCount = running + pending;
  const effectiveTotal = workingCount + completed;
  out.completedCount = completed;
  out.totalCount = effectiveTotal;

  if (workingCount === 0) {
    out.active = false;
    out.allCompleted = completed > 0 && paused === 0 && failed === 0;
    return out;
  }

  out.active = true;
  if (knownTotal > 0) {
    out.percent = Math.max(0, Math.min(99, Math.floor(knownReceived * 100 / knownTotal)));
    out.indeterminate = false;
  } else if (effectiveTotal > 1 && completed > 0) {
    out.percent = Math.max(0, Math.min(99, Math.floor(completed * 100 / effectiveTotal)));
    out.indeterminate = false;
  } else {
    out.percent = 0;
    out.indeterminate = true;
  }

  const speedPart = totalSpeedBps > 0 ? ' · ' + formatSpeed(totalSpeedBps) : '';
  if (workingCount === 1 && completed === 0 && activeSample) {
    out.title = baseFileName(activeSample.relativePath);
    out.detail = (out.indeterminate ? '正在下载' : `正在下载 · ${out.percent}%`) + speedPart;
  } else {
    out.title = `FlowGet 正在下载 (${workingCount} 项进行中)`;
    out.detail = `已完成 ${completed}/${effectiveTotal}` + (out.indeterminate ? '' : ` · ${out.percent}%`) + speedPart;
  }
  return out;
}

/**
 * 实况窗与通知栏单聚合进度控制器：
 * 1. 优先尝试 HarmonyOS LiveViewKit 实况窗（状态栏胶囊 + 锁屏进度卡片）；
 * 2. 若设备不支持或当前包尚未获批 AGC 实况窗权益，自动无缝降级到 NotificationKit downloadTemplate 系统进度通知；
 * 3. 全队列合并为单一聚合进度并节流刷新，后台与 UI 解耦，不干扰下载吞吐。
 */
export class LiveProgress {
  private context: common.UIAbilityContext;
  private pref: preferences.Preferences | undefined = undefined;
  private enabled: boolean = true;
  private transferCard: backgroundTaskManager.ContinuousTaskNotification | undefined = undefined;
  private transferBlocked: boolean = false;
  private transferListening: boolean = false;
  private transferUpdatedAt: number = 0;
  private transferSignature: string = '';
  private transferWarning: string = '';
  private onTransferCancel = (info: backgroundTaskManager.ContinuousTaskCancelInfo): void => {
    if (this.transferCard && this.transferCard.continuousTaskId === info.id) {
      this.transferCard = undefined;
      this.transferBlocked = true;
      this.transferWarning = '系统已停止后台进度通知';
    }
  };
  private liveViewUnavailable: boolean = false;
  private liveViewRunning: boolean = false;
  private liveSequence: number = 0;
  private lastLiveAt: number = 0;
  private lastLivePercent: number = -1;

  private notifyAsked: boolean = false;
  private notifyAuthorized: boolean = false;
  private slotReady: boolean = false;
  private lastNotifyError: string = '';
  private templateChecked: boolean = false;
  private templateSupported: boolean = false;
  private notifyShowing: boolean = false;
  private lastNotifyAt: number = 0;
  private lastSignature: string = '';
  private fileDoneSeq: number = 0;
  private batchDoneCount: number = 0;
  private batchDoneLastAt: number = 0;
  private batchDoneLatestName: string = '';
  private batchDoneLatestSize: number = 0;
  private batchDoneTimer: number = -1;
  private clickAgent: WantAgent | undefined = undefined;
  private filesClickAgent: WantAgent | undefined = undefined;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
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
      if (!canIUse('SystemCapability.Notification.LiveView')) {
        this.liveViewUnavailable = true;
      }
    } catch (_) {
      this.liveViewUnavailable = true;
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
    const permPart = this.notifyAuthorized ? '系统通知已授权' : '系统通知未授权（请点下方测试通知触发授权）';
    if (this.transferCard) return '系统下载进度通知运行中';
    if (this.transferWarning) return this.transferWarning + ' · ' + permPart;
    const errPart = this.lastNotifyError ? ` · 最近异常：${this.lastNotifyError}` : '';
    if (this.liveViewRunning) return `实况窗运行中 · ${permPart}${errPart}`;
    if (!this.liveViewUnavailable) return `已开启（优先实况窗，自动降级通知栏）· ${permPart}${errPart}`;
    return `已开启（通知栏进度与完成提醒）· ${permPart}${errPart}`;
  }

  async setEnabled(on: boolean): Promise<void> {
    this.enabled = on;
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
        this.lastNotifyError = `授权失败(${code}): ${err && err.message ? err.message : '未知错误'}`;
      }
      this.notifyAuthorized = false;
      return false;
    }
  }

  private async buildLiveViewPayload(state: AggregateState, seq: number, finished: boolean): Promise<liveViewManager.LiveView> {
    const agent = await this.ensureWantAgent();
    const pct = finished ? 100 : state.percent;
    const progressLayout: liveViewManager.ProgressLayout = {
      layoutType: liveViewManager.LayoutType.LAYOUT_TYPE_PROGRESS,
      progress: pct,
      color: '#FF2563EB',
      backgroundColor: '#FFE4EDFF',
      indicatorType: liveViewManager.IndicatorType.INDICATOR_TYPE_UP,
      indicatorIcon: 'live_capsule.png',
      lineType: liveViewManager.LineType.LINE_TYPE_DOTTED_LINE,
      nodeIcons: ['live_node.png', 'live_node.png']
    };
    const capsule: liveViewManager.TextCapsule = {
      type: liveViewManager.CapsuleType.CAPSULE_TYPE_TEXT,
      status: 1,
      icon: 'live_capsule.png',
      backgroundColor: '#FF2563EB',
      title: finished ? '已完成' : (state.indeterminate ? '下载中' : `${pct}%`)
    };
    const primary: liveViewManager.PrimaryData = {
      title: finished ? 'FlowGet 下载完成' : state.title,
      content: [
        { text: finished ? `已完成 ${state.completedCount} 个文件` : state.detail, textColor: '#FF71717A' }
      ],
      keepTime: finished ? 1 : 0,
      clickAction: agent,
      layoutData: progressLayout
    };
    const view: liveViewManager.LiveView = {
      id: LIVE_VIEW_ID,
      event: 'DELIVERY',
      sequence: seq,
      isMute: true,
      liveViewData: {
        primary: primary,
        capsule: capsule
      }
    };
    return view;
  }

  private async tryUpdateLiveView(state: AggregateState): Promise<boolean> {
    if (this.liveViewUnavailable) return false;
    try {
      const enabledOnSystem = await liveViewManager.isLiveViewEnabled();
      if (!enabledOnSystem) {
        this.liveViewUnavailable = true;
        return false;
      }
      const now = Date.now();
      if (!this.liveViewRunning) {
        this.liveSequence = 1;
        const payload = await this.buildLiveViewPayload(state, this.liveSequence, false);
        await liveViewManager.startLiveView(payload);
        this.liveViewRunning = true;
        this.lastLiveAt = now;
        this.lastLivePercent = state.percent;
        return true;
      }
      // 严格遵守华为实况窗频控（5 分钟限流）：至少间隔 12 秒或进度变化 >= 10% 才刷新。
      if (now - this.lastLiveAt < 12000 && Math.abs(state.percent - this.lastLivePercent) < 10) {
        return true;
      }
      this.liveSequence++;
      const payload = await this.buildLiveViewPayload(state, this.liveSequence, false);
      await liveViewManager.updateLiveView(payload);
      this.lastLiveAt = now;
      this.lastLivePercent = state.percent;
      return true;
    } catch (_) {
      // 未获批 AGC 实况窗权益或参数受设备限制时，本次会话标记降级到标准下载进度通知。
      this.liveViewUnavailable = true;
      this.liveViewRunning = false;
      return false;
    }
  }

  private async stopLiveViewIfRunning(state: AggregateState, completed: boolean): Promise<void> {
    if (!this.liveViewRunning) return;
    this.liveViewRunning = false;
    try {
      this.liveSequence++;
      const payload = await this.buildLiveViewPayload(state, this.liveSequence, completed);
      await liveViewManager.stopLiveView(payload);
    } catch (_) {}
  }

  private async publishFallbackNotification(state: AggregateState): Promise<void> {
    const now = Date.now();
    const sig = `${state.title}|${state.detail}|${state.percent}|${state.indeterminate ? 1 : 0}`;
    if (this.notifyShowing && sig === this.lastSignature) return;
    if (this.notifyShowing && now - this.lastNotifyAt < 1500) return;

    if (!await this.ensureNotificationPermission()) return;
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
          additionalText: state.indeterminate ? '' : `${state.percent}%`
        }
      }
    };

    if (this.templateSupported) {
      const templateData: Record<string, Object> = {
        'title': state.title,
        'fileName': state.detail,
        'progressValue': state.percent,
        'progressMaxValue': 100,
        'isProgressIndeterminate': state.indeterminate
      };
      req.template = {
        name: 'downloadTemplate',
        data: templateData
      };
    }

    try {
      await notificationManager.publish(req);
      this.notifyShowing = true;
      this.lastNotifyAt = now;
      this.lastSignature = sig;
      this.lastNotifyError = '';
    } catch (e) {
      const err = e as BusinessError;
      this.lastNotifyError = `进度通知失败(${err && err.code !== undefined ? err.code : 0})`;
    }
  }

  private async finishFallbackNotification(completedCount: number, notifyCompletion: boolean): Promise<void> {
    if (this.notifyShowing) {
      this.notifyShowing = false;
      this.lastSignature = '';
      try { await notificationManager.cancel(NOTIFY_PROGRESS_ID); } catch (_) {}
    }
    if (!notifyCompletion || completedCount <= 0) return;
    try {
      if (!await this.ensureNotificationPermission(false)) return;
      const agent = await this.ensureWantAgent(2);
      const doneReq: notificationManager.NotificationRequest = {
        id: NOTIFY_DONE_ID,
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        isAlertOnce: false,
        wantAgent: agent,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: 'FlowGet 下载完成',
            text: `已完成 ${completedCount} 个文件，点击查看`,
            additionalText: '100%'
          }
        }
      };
      await notificationManager.publish(doneReq);
      this.lastNotifyError = '';
    } catch (e) {
      const err = e as BusinessError;
      this.lastNotifyError = `汇总通知失败(${err && err.code !== undefined ? err.code : 0})`;
    }
  }

  private async publishCompletedBanner(title: string, text: string, notifyId: number): Promise<void> {
    try {
      if (!await this.ensureNotificationPermission(false)) return;
      const agent = await this.ensureWantAgent(2);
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
    }
  }

  /** 单个文件下载完成时推送完成通知；2 秒内连续完成多个文件自动合并防刷屏限流。 */
  async notifyFileCompleted(relativePath: string, sizeBytes: number): Promise<void> {
    if (!this.enabled) return;
    const now = Date.now();
    const name = baseFileName(relativePath);
    if (now - this.batchDoneLastAt > 2000 && this.batchDoneTimer < 0) {
      this.batchDoneCount = 1;
      this.batchDoneLastAt = now;
      this.batchDoneLatestName = name;
      this.batchDoneLatestSize = sizeBytes;
      const notifyId = NOTIFY_FILE_BASE_ID + (this.fileDoneSeq % 100);
      this.fileDoneSeq++;
      await this.publishCompletedBanner('已下载完成', `${name}（${formatBytes(sizeBytes)}）`, notifyId);
      return;
    }
    this.batchDoneCount++;
    this.batchDoneLastAt = now;
    this.batchDoneLatestName = name;
    this.batchDoneLatestSize = sizeBytes;
    if (this.batchDoneTimer >= 0) {
      clearTimeout(this.batchDoneTimer);
    }
    this.batchDoneTimer = setTimeout(() => {
      this.batchDoneTimer = -1;
      const count = this.batchDoneCount;
      const latest = this.batchDoneLatestName;
      const size = this.batchDoneLatestSize;
      this.batchDoneCount = 0;
      const title = count > 1 ? `已下载完成 ${count} 个文件` : '已下载完成';
      const text = count > 1 ? `最新：${latest}（${formatBytes(size)}），点击查看全部` : `${latest}（${formatBytes(size)}）`;
      this.publishCompletedBanner(title, text, NOTIFY_DONE_ID);
    }, 1500);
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
      return msg;
    }
  }

  // API 12+ 系统数据传输通知只能更新系统返回的 ID，不创建或操作下载任务。
  private async releaseTransferCard(): Promise<void> {
    if (this.transferListening) {
      try { backgroundTaskManager.off('continuousTaskCancel', this.onTransferCancel); } catch (_) {}
      this.transferListening = false;
    }
    this.transferSignature = '';
    this.transferUpdatedAt = 0;
    if (!this.transferCard) return;
    this.transferCard = undefined;
    try { await backgroundTaskManager.stopBackgroundRunning(this.context); } catch (_) {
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
      const signature = state.title + '|' + state.detail;
      if (this.transferSignature && (now - this.transferUpdatedAt < 1500 ||
        (signature === this.transferSignature && now - this.transferUpdatedAt < 30000))) return true;
      const request: notificationManager.NotificationRequest = {
        id: this.transferCard.notificationId,
        notificationSlotType: notificationManager.SlotType.LIVE_VIEW,
        isAlertOnce: true,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_SYSTEM_LIVE_VIEW,
          systemLiveView: { typeCode: 8, title: state.title, text: state.detail }
        },
        template: {
          name: 'downloadTemplate',
          data: { 'title': state.title, 'fileName': state.detail, 'progressValue': state.percent }
        }
      };
      await notificationManager.publish(request);
      this.transferSignature = signature;
      this.transferUpdatedAt = now;
      return true;
    } catch (e) {
      this.transferBlocked = true;
      this.transferWarning = '系统后台进度不可用，已降级（' + (e as BusinessError).code + '）';
      await this.releaseTransferCard();
      return false;
    }
  }

  /** 由 DownloadService.tick() 调用，按当前任务队列同步单聚合实况进度。 */
  async sync(tasks: DownloadTask[], totalSpeedBps: number = 0): Promise<void> {
    if (!this.enabled) return;
    // 只为非托管分片传输申请系统卡片，排除旧任务，避免历史总量压低进度变化。
    const running = tasks.filter((t: DownloadTask) => t.status === TaskState.Running);
    const needsCard = running.some((t: DownloadTask) => t.engineId.startsWith('rcp:'));
    if (needsCard) {
      const current = computeAggregate(running, totalSpeedBps);
      if (await this.updateTransferCard(current)) {
        if (this.liveViewRunning || this.notifyShowing) {
          await this.stopLiveViewIfRunning(current, false);
          await this.finishFallbackNotification(0, false);
        }
        return;
      }
      if (!this.enabled) return;
    } else {
      this.transferBlocked = false;
      this.transferWarning = '';
      await this.releaseTransferCard();
    }
    const state = computeAggregate(tasks, totalSpeedBps);
    if (!state.active) {
      const wasActive = this.liveViewRunning || this.notifyShowing;
      await this.stopLiveViewIfRunning(state, state.allCompleted);
      await this.finishFallbackNotification(state.completedCount, wasActive && state.allCompleted);
      return;
    }
    const handledByLiveView = await this.tryUpdateLiveView(state);
    if (handledByLiveView) {
      // 若实况窗已接管，确保不重复显示降级通知。
      if (this.notifyShowing) {
        this.notifyShowing = false;
        try { await notificationManager.cancel(NOTIFY_PROGRESS_ID); } catch (_) {}
      }
      return;
    }
    await this.publishFallbackNotification(state);
  }

  async dismissAll(): Promise<void> {
    this.transferBlocked = false;
    this.transferWarning = '';
    await this.releaseTransferCard();
    const empty = new AggregateState();
    await this.stopLiveViewIfRunning(empty, false);
    if (this.notifyShowing) {
      this.notifyShowing = false;
      this.lastSignature = '';
      try { await notificationManager.cancel(NOTIFY_PROGRESS_ID); } catch (_) {}
    }
  }
}
