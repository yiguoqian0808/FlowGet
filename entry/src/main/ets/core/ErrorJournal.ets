// 数值同时用作缺少平台错误码时的稳定编号。只从下列固定文案生成日志和弹窗。
export enum Issue {
  Startup = 1001, Async = 1002, Crash = 1003, Freeze = 1004,
  Resolve = 2001, Queue = 2002, Refresh = 2003, Start = 2004, Transfer = 2005,
  Inspect = 2006, Save = 2007, Control = 2008, Remove = 2009, Preflight = 2010,
  Files = 3001, Export = 3002, History = 3003, Clipboard = 3004,
  Login = 4001, Session = 4002, Sync = 4003, Update = 4004,
  LiveStart = 5001, LiveUpdate = 5002, Capsule = 5003, LiveStop = 5004, LiveCheck = 5005,
  Background = 5101, Notification = 5102, Banner = 5103, Permission = 5104
}

export function issueTitle(kind: Issue): string {
  switch (kind) {
    case Issue.Startup: return '应用初始化失败';
    case Issue.Async: return '异步操作出现未处理异常';
    case Issue.Crash: return '系统报告了应用崩溃';
    case Issue.Freeze: return '系统报告了应用卡顿';
    case Issue.Resolve: return '链接解析失败';
    case Issue.Preflight: return '检查下载目标失败';
    case Issue.Queue: return '加入下载队列失败';
    case Issue.Refresh: return '刷新任务状态失败';
    case Issue.Start: return '启动下载失败';
    case Issue.Transfer: return '文件下载失败';
    case Issue.Inspect: return '无法确认下载状态';
    case Issue.Save: return '文件保存未确认';
    case Issue.Control: return '下载任务操作失败';
    case Issue.Remove: return '移除任务失败';
    case Issue.Files: return '文件操作失败';
    case Issue.Export: return '文件另存失败';
    case Issue.History: return '下载历史操作失败';
    case Issue.Clipboard: return '剪贴板操作失败';
    case Issue.Login: return '华为账号登录失败';
    case Issue.Session: return '平台登录会话操作失败';
    case Issue.Sync: return '云同步失败';
    case Issue.Update: return '检查更新失败';
    case Issue.LiveStart: return '实况窗创建失败';
    case Issue.LiveUpdate: return '实况窗更新失败';
    case Issue.Capsule: return '实况窗胶囊显示失败';
    case Issue.LiveStop: return '实况窗结束失败';
    case Issue.LiveCheck: return '实况窗状态查询失败';
    case Issue.Background: return '后台传输通知异常';
    case Issue.Notification: return '下载进度通知失败';
    case Issue.Banner: return '完成通知发送失败';
    case Issue.Permission: return '通知授权或设置异常';
    default: return '';
  }
}

export class ErrorRow {
  kind: Issue = Issue.Async;
  code: string = '';
  at: number = 0;
  count: number = 1;
  unread: boolean = true;
}

// 任意异常文本可能含有路径或鉴权参数。只提取明确标注的数值错误码。
export function errorCode(kind: Issue, cause?: Object): string {
  const fallback = 'FG-' + kind.toString();
  if (cause === undefined || cause === null) return fallback;
  const fields = cause as Record<string, Object>;
  const value = typeof cause === 'number' ? cause : fields['code'];
  if (typeof value === 'number' || typeof value === 'string') {
    const code = value.toString();
    if (/^-?[1-9]\d{0,9}$/.test(code)) return code;
  }
  const message = typeof cause === 'string' ? cause : fields['message'];
  if (typeof message !== 'string') return fallback;
  const http = message.match(/\bHTTP\s+([45]\d{2})\b/i);
  if (http) return 'HTTP ' + http[1];
  const explicit = message.match(/(?:错误码\s*|\bcode\s+|系统下载未完成（)(-?[1-9]\d{0,9})(?!\d)/i);
  return explicit ? explicit[1] : fallback;
}

export class ErrorJournal {
  private rows: ErrorRow[] = [];

  add(kind: Issue, cause: Object | undefined, now: number): ErrorRow {
    const code = errorCode(kind, cause);
    const index = this.rows.findIndex((item: ErrorRow) => item.kind === kind && item.code === code);
    const row = new ErrorRow();
    row.kind = kind;
    row.code = code;
    row.at = now;
    if (index >= 0) {
      const last = this.rows[index];
      if (now >= last.at && now - last.at < 60000) {
        row.count = last.count + 1;
        row.unread = last.unread;
        this.rows.splice(index, 1);
      }
    }
    this.rows.unshift(row);
    if (this.rows.length > 100) this.rows.pop();
    return row;
  }

  list(unreadOnly: boolean = false): ErrorRow[] {
    return this.rows.filter((row: ErrorRow) => !unreadOnly || row.unread);
  }

  acknowledge(): void {
    for (const row of this.rows) row.unread = false;
  }

  clear(): void {
    this.rows = [];
  }

  serialize(): string {
    return JSON.stringify(this.rows);
  }

  restore(data: string): void {
    try {
      const saved = JSON.parse(data) as ErrorRow[];
      if (!Array.isArray(saved)) return;
      this.rows = [];
      for (const item of saved.slice(0, 100)) {
        if (!item || !issueTitle(item.kind) || !Number.isSafeInteger(item.at) || item.at <= 0 ||
          !Number.isSafeInteger(item.count) || item.count < 1 || typeof item.code !== 'string' ||
          !/^(FG-\d{4}|HTTP [45]\d{2}|-?[1-9]\d{0,9})$/.test(item.code)) continue;
        const row = new ErrorRow();
        row.kind = item.kind;
        row.at = item.at;
        row.code = item.code;
        row.count = item.count;
        row.unread = item.unread === true;
        this.rows.push(row);
      }
    } catch (_) { /* 损坏的诊断记录不妨碍应用启动。 */ }
  }
}
