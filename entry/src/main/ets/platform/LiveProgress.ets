import { liveViewManager } from '@kit.LiveViewKit';
import { notificationManager } from '@kit.NotificationKit';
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
  private liveViewUnavailable: boolean = false;
  private liveViewRunning: boolean = false;
  private liveSequence: number = 0;
  private lastLiveAt: number = 0;
  private lastLivePercent: number = -1;

  private notifyAsked: boolean = false;
  private templateChecked: boolean = false;
  private templateSupported: boolean = false;
  private notifyShowing: boolean = false;
  private lastNotifyAt: number = 0;
  private lastSignature: string = '';
  private fileDoneSeq: number = 0;
  private clickAgent: WantAgent | undefined = undefined;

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
  }

  isEnabled(): boolean {
    return this.enabled;
  }

  statusText(): string {
    if (!this.enabled) return '已关闭';
    if (this.liveViewRunning) return '实况窗与状态栏胶囊运行中';
    if (!this.liveViewUnavailable) return '已开启（优先实况窗，未获权益时自动降级通知栏进度）';
    return '已开启（通知栏聚合进度 · 实况窗权益获批后自动升级）';
  }

  async setEnabled(on: boolean): Promise<void> {
    this.enabled = on;
    if (this.pref) {
      try {
        await this.pref.put('enabled', on);
        await this.pref.flush();
      } catch (_) {}
    }
    if (!on) {
      await this.dismissAll();
    }
  }

  private async ensureWantAgent(): Promise<WantAgent | undefined> {
    if (this.clickAgent) return this.clickAgent;
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [
          {
            bundleName: this.context.abilityInfo.bundleName,
            abilityName: 'EntryAbility'
          }
        ],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      this.clickAgent = await wantAgent.getWantAgent(info);
      return this.clickAgent;
    } catch (_) {
      return undefined;
    }
  }

  private async ensureNotificationPermission(): Promise<boolean> {
    try {
      const ok = await notificationManager.isNotificationEnabled();
      if (ok) return true;
      if (this.notifyAsked) return false;
      this.notifyAsked = true;
      await notificationManager.requestEnableNotification(this.context);
      return await notificationManager.isNotificationEnabled();
    } catch (_) {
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
      notificationSlotType: notificationManager.SlotType.CONTENT_INFORMATION,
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
    } catch (_) {}
  }

  private async finishFallbackNotification(completedCount: number, notifyCompletion: boolean): Promise<void> {
    if (this.notifyShowing) {
      this.notifyShowing = false;
      this.lastSignature = '';
      try { await notificationManager.cancel(NOTIFY_PROGRESS_ID); } catch (_) {}
    }
    if (!notifyCompletion || completedCount <= 0) return;
    try {
      if (!await notificationManager.isNotificationEnabled()) return;
      const agent = await this.ensureWantAgent();
      const doneReq: notificationManager.NotificationRequest = {
        id: NOTIFY_DONE_ID,
        notificationSlotType: notificationManager.SlotType.CONTENT_INFORMATION,
        isAlertOnce: true,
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
    } catch (_) {}
  }

  /** 单个文件下载完成时立即推送一条完成通知。 */
  async notifyFileCompleted(relativePath: string, sizeBytes: number): Promise<void> {
    if (!this.enabled) return;
    try {
      if (!await this.ensureNotificationPermission()) return;
      const agent = await this.ensureWantAgent();
      const name = baseFileName(relativePath);
      const notifyId = NOTIFY_FILE_BASE_ID + (this.fileDoneSeq % 100);
      this.fileDoneSeq++;
      const req: notificationManager.NotificationRequest = {
        id: notifyId,
        notificationSlotType: notificationManager.SlotType.CONTENT_INFORMATION,
        wantAgent: agent,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: '已下载完成',
            text: `${name}（${formatBytes(sizeBytes)}）`,
            additionalText: '100%'
          }
        }
      };
      await notificationManager.publish(req);
    } catch (_) {}
  }

  /** 由 DownloadService.tick() 调用，按当前任务队列同步单聚合实况进度。 */
  async sync(tasks: DownloadTask[], totalSpeedBps: number = 0): Promise<void> {
    if (!this.enabled) return;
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
    const empty = new AggregateState();
    await this.stopLiveViewIfRunning(empty, false);
    if (this.notifyShowing) {
      this.notifyShowing = false;
      this.lastSignature = '';
      try { await notificationManager.cancel(NOTIFY_PROGRESS_ID); } catch (_) {}
    }
  }
}
