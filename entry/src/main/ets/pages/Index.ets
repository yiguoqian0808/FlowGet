import { webview } from '@kit.ArkWeb';
import { classifyLink, LinkKind, platformLabel } from '../providers/Provider';
import { common } from '@kit.AbilityKit';
import { DownloadService, WebTarget } from '../services/DownloadService';
import { DownloadTask, TaskState, Snapshot, summarize, batchPercent, TransferSpec, BatchSummary, groupBatches } from '../core/Models';
import { resolveInputBatch } from '../platform/LinkResolver';
import { parseInputs } from '../core/ShareText';
import { RecoveryPlan } from '../core/Recovery';
import { Tokens as T } from '../design/Tokens';
@Entry
@Component
struct Index {
  @State tab: number = 0;
  @State wide: boolean = false;
  @State rows: DownloadTask[] = [];
  @State stats: Snapshot = new Snapshot();
  @State input: string = '';
  @State notice: string = '';
  @State ready: boolean = false;
  @State busy: boolean = false;
  @State previewText: string = '';
  @State previewOpen: boolean = false;
  @State inputCount: number = 0;
  @State inputPlatforms: string = '';
  @State webOpen: boolean = false;
  @State webUrl: string = '';
  @State webOrigin: string = '';
  @State webStatus: string = '';
  @State webBusy: boolean = false;
  @State webAllow: boolean = false;
  @State webPercent: number = 0;
  private webController: webview.WebviewController = new webview.WebviewController();
  private webDelegate: webview.WebDownloadDelegate | undefined = undefined;
  private webEpoch: number = 0;
  private webGuid: string = '';
  private webId: string = '';
  private webItem: webview.WebDownloadItem | undefined = undefined;
  @State filter: number = 0;
  @State batch: string = '';
  @State page: number = 0;
  @State batches: BatchSummary[] = [];
  @State labels: string[] = ['首页','下载','文件','账号'];
  private service: DownloadService | undefined = undefined;
  private timer: number = -1;
  private specs: TransferSpec[] = [];
  aboutToAppear(): void { this.init(); }
  aboutToDisappear(): void { if (this.timer >= 0) clearInterval(this.timer); this.timer = -1; }
  private async init(): Promise<void> {
    try { const context = this.getUIContext().getHostContext() as common.UIAbilityContext; this.service = new DownloadService(context); await this.service.initialize(context); this.ready = true; await this.refresh(); this.timer = setInterval(() => { this.refresh(); }, 1000); }
    catch (_) { this.notice = '初始化失败，请重启应用检查存储权限'; }
  }
  private async refresh(): Promise<void> { if (!this.service || this.busy) return; this.busy = true; try { await this.service.tick(); this.rows = this.service.list(); this.stats = summarize(this.rows); this.batches = groupBatches(this.rows); } catch (_) { this.notice = '任务状态同步失败，稍后自动重试'; } finally { this.busy = false; } }

  private inputChanged(value: string): void {
    this.input = value; this.previewOpen = false;
    try {
      const items = parseInputs(value); this.inputCount = items.length;
      const labels: string[] = [];
      for (const item of items) { const label = platformLabel(item.url); if (!labels.includes(label)) labels.push(label); }
      this.inputPlatforms = labels.join(' · ');
    } catch (_) { this.inputCount = 0; this.inputPlatforms = ''; }
  }
  private openWeb(): void {
    if (!this.ready || this.busy || this.webBusy) return;
    try {
      const entries = parseInputs(this.input);
      if (entries.length !== 1 || classifyLink(entries[0].url) === LinkKind.Direct || !/^https:\/\//i.test(entries[0].url)) throw new Error('请选择一个 HTTPS 平台分享链接');
      this.webUrl = entries[0].url;
      const host = /^https:\/\/([^/?#]+)/i.exec(this.webUrl);
      this.webOrigin = host ? host[1] : '';
      this.webController = new webview.WebviewController();
      this.webEpoch++; this.webAllow = false; this.webGuid = ''; this.webId = ''; this.webPercent = 0;
      this.webStatus = '在官方网页完成登录或提取码验证，然后允许一次下载。';
      this.previewOpen = false; this.notice = ''; this.webOpen = true;
    } catch (_) { this.notice = '网页授权下载仅接受一个已识别的 HTTPS 平台分享链接'; }
  }
  private closeWeb(): void {
    if (this.webBusy) return;
    this.webEpoch++; this.webAllow = false; this.webOpen = false; this.webUrl = ''; this.webOrigin = ''; this.webDelegate = undefined; this.webItem = undefined;
  }
  private setupWeb(): void {
    const epoch = this.webEpoch;
    const delegate = new webview.WebDownloadDelegate();
    delegate.onBeforeDownload((item: webview.WebDownloadItem) => { this.beginWebDownload(item, epoch); });
    delegate.onDownloadUpdated((item: webview.WebDownloadItem) => {
      if (epoch !== this.webEpoch || item.getGuid() !== this.webGuid) return;
      this.webItem = item;
      const n = item.getPercentComplete(); this.webPercent = n < 0 ? 0 : Math.min(99, n);
      if (this.service && this.webId) this.service.updateWeb(this.webId, item.getReceivedBytes(), item.getTotalBytes());
    });
    delegate.onDownloadFinish((item: webview.WebDownloadItem) => { this.endWebDownload(item, epoch, true); });
    delegate.onDownloadFailed((item: webview.WebDownloadItem) => { this.endWebDownload(item, epoch, false); });
    this.webDelegate = delegate; this.webController.setDownloadDelegate(delegate);
  }
  private async beginWebDownload(item: webview.WebDownloadItem, epoch: number): Promise<void> {
    if (epoch !== this.webEpoch || !this.webOpen || !this.webAllow || this.webBusy || !this.service || !/^https:\/\//i.test(item.getUrl())) {
      try { item.cancel(); } catch (_) {}
      return;
    }
    this.webAllow = false; this.webBusy = true; this.webGuid = item.getGuid(); this.webItem = item;
    this.webStatus = '正在准备网页下载'; this.webPercent = 0;
    try {
      const target: WebTarget = await this.service.beginWeb(item.getSuggestedFileName(), item.getTotalBytes());
      if (epoch !== this.webEpoch || this.webGuid !== item.getGuid()) { await this.service.failWeb(target.id); try { item.cancel(); } catch (_) {} return; }
      this.webId = target.id;
      item.start(target.path); this.webStatus = '网页下载中';
    } catch (_) {
      try { item.cancel(); } catch (_) {}
      if (this.webId && this.service) { try { await this.service.failWeb(this.webId); } catch (_) {} }
      if (epoch !== this.webEpoch || this.webGuid !== item.getGuid()) return;
      this.webBusy = false; this.webGuid = ''; this.webId = ''; this.webItem = undefined;
      this.webStatus = '无法启动下载：检查文件名、已有文件或并发数量，再重新允许下载。';
    }
  }
  private async endWebDownload(item: webview.WebDownloadItem, epoch: number, success: boolean): Promise<void> {
    if (epoch !== this.webEpoch || item.getGuid() !== this.webGuid) return;
    const id = this.webId;
    this.webGuid = ''; this.webId = ''; this.webItem = undefined;
    try {
      if (id && this.service) {
        if (success && await this.service.finishWeb(id, item.getTotalBytes())) {
          this.webPercent = 100; this.webStatus = '已完成，可在下载和文件页面查看并导出。';
        } else if (success) { this.webStatus = '网页完成，但本地文件待确认。'; }
        else { await this.service.failWeb(id); this.webStatus = '网页下载失败或取消，请重新发起。'; }
      } else { this.webStatus = '网页下载未开始。'; }
    } catch (_) { this.webStatus = '网页任务状态同步失败，请检查下载列表。'; }
    finally { this.webBusy = false; }
  }
  private stopWeb(): void {
    if (!this.webItem || !this.webBusy) return;
    try {
      this.webItem.cancel();
      this.webStatus = '正在取消网页下载';
    } catch (_) { this.webStatus = '取消未确认，等待浏览器状态回调。'; }
  }
  @Builder webPage() {
    Column({space:8}) {
      Row({space:8}) {
        Button('返回').enabled(!this.webBusy).onClick(()=>{this.closeWeb();});
        Text(this.webOrigin).fontSize(13).fontColor(T.muted).layoutWeight(1).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis});
      }.width('100%').padding(8)
      Text(this.webStatus).fontSize(13).fontColor(T.ink).width('100%').padding(8)
      Row({space:8}) {
        Button(this.webAllow ? '已允许一次下载' : '允许下一次网页下载').enabled(!this.webBusy && !this.webAllow).onClick(()=>{this.webAllow=true; this.webStatus='请点击官方网页的下载按钮。';})
        if(this.webBusy) { Button('取消下载').onClick(()=>{this.stopWeb();}); }
      }.padding(8)
      if(this.webBusy || this.webPercent===100) { Progress({value:this.webPercent,total:100,type:ProgressType.Linear}).color(T.accent); }
      Web({src:this.webUrl,controller:this.webController})
        .javaScriptAccess(true).domStorageAccess(true).fileAccess(false).mixedMode(MixedMode.None)
        .onControllerAttached(()=>{this.setupWeb();})
        .onLoadIntercept((event)=>{
          if (!event) return true;
          const address=event.data.getRequestUrl();
          return address !== 'about:blank' && !/^https:\/\//i.test(address);
        })
        .onPageBegin((event)=>{
          if (!event) return;
          const host=/^https:\/\/([^/?#]+)/i.exec(event.url);
          this.webOrigin=host ? host[1] : '';
        })
        .layoutWeight(1).width('100%')
    }.width('100%').height('100%').backgroundColor(T.surface)
  }
  private async preview(): Promise<void> { if (!this.service || !this.ready || this.busy) return; this.busy = true; this.notice = ''; this.previewOpen = false; const submitted = this.input; try { const parsed = await resolveInputBatch(submitted); if (this.input !== submitted) return; const p = await this.service.preview(parsed); if (this.input !== submitted) return; this.specs = parsed; this.previewText = `唯一文件 ${p.scanned} 个 · 已存在 ${p.complete} 个 · 队列中 ${p.active} 个 · 重复条目 ${p.duplicates} 个 · 冲突 ${p.conflicts.length} 个 · 待下载 ${p.candidates.length} 个`; this.previewOpen = true; } catch (e) { this.notice = (e as Error).message || '无法解析输入'; } finally { this.busy = false; } }
  private async confirm(): Promise<void> { if (!this.service || this.busy || !this.previewOpen) return; this.busy = true; try { const p: RecoveryPlan = await this.service.enqueue(this.specs); this.previewOpen = false; this.input = ''; this.inputCount = 0; this.inputPlatforms = ''; this.notice = `已入队 ${p.candidates.length} 个文件`; this.rows = this.service.list(); this.stats = summarize(this.rows); this.batches = groupBatches(this.rows); this.tab = 1; this.batch = ''; this.page = 0; } catch (e) { this.notice = (e as Error).message || '入队失败'; } finally { this.busy = false; } }
  private async toggle(id: string): Promise<void> { if (!this.service || this.busy) return; this.busy = true; try { await this.service.toggle(id); this.rows = this.service.list(); this.stats = summarize(this.rows); this.batches = groupBatches(this.rows); } catch (_) { this.notice = '操作未完成，请检查任务状态'; } finally { this.busy = false; } }
  private async retry(id: string): Promise<void> { if (!this.service || this.busy) return; this.busy=true; try { await this.service.retry(id); this.rows=this.service.list();this.stats=summarize(this.rows);this.batches=groupBatches(this.rows); } catch (_) { this.notice='无法重试：目标文件已存在或原系统任务未释放'; } finally {this.busy=false;} }
  private async exportFile(id: string): Promise<void> { if (!this.service || this.busy) return; this.busy = true; try { if (await this.service.export(id)) this.notice = '已导出文件'; } catch (_) { this.notice = '导出失败，请重新选择保存位置'; } finally { this.busy = false; } }
  private displayState(t: DownloadTask): string { switch(t.status) { case TaskState.Pending: return '排队中'; case TaskState.Preparing: return '准备下载'; case TaskState.Running: return '下载中'; case TaskState.Waiting: return '等待网络或系统资源'; case TaskState.Paused: return '已暂停'; case TaskState.Completed: return '已完成'; case TaskState.Failed: return '失败'; default: return '状态待确认'; } }
  private percent(t: DownloadTask): number { return t.status === TaskState.Completed ? 100 : (t.total > 0 ? Math.max(0,Math.min(99,Math.floor(t.received * 100 / t.total))) : 0); }
  private visible(): DownloadTask[] { return this.rows.filter((t: DownloadTask) => this.tab === 2 ? t.status === TaskState.Completed : (this.batch === '' || t.batchId === this.batch) && (this.filter === 0 || (this.filter === 1 && t.status !== TaskState.Completed && t.status !== TaskState.Failed) || (this.filter === 2 && t.status === TaskState.Completed) || (this.filter === 3 && t.status === TaskState.Failed))); }
  @Builder nav() { Flex({direction: this.wide ? FlexDirection.Column : FlexDirection.Row, justifyContent: FlexAlign.SpaceEvenly}) { ForEach(this.labels,(label: string,index: number) => { Button(label).type(ButtonType.Normal).borderRadius(16).backgroundColor(this.tab === index ? T.progress : Color.Transparent).fontColor(this.tab === index ? T.accent : T.muted).fontSize(15).height(48).onClick(() => { animateTo({duration:T.motion,curve:Curve.EaseOut},() => {this.tab=index; this.page=0; this.batch='';}); }); },(label: string) => label) }.padding(8).backgroundColor(T.surface).width(this.wide ? 132 : '100%').height(this.wide ? '100%' : 64) }
  @Builder stat(label: string, value: number) { Column({space:8}) { Text(value.toString()).fontSize(36).fontWeight(FontWeight.Bold).fontColor(T.ink); Text(label).fontSize(14).fontColor(T.muted); }.alignItems(HorizontalAlign.Start).padding(T.padding).backgroundColor(T.surface).borderRadius(T.radius).layoutWeight(1) }
  @Builder home() { Scroll() { Column({space:T.gap}) { Text('FlowGet').fontSize(36).fontWeight(FontWeight.Bold).fontColor(T.ink); Column({space:12}) { Text('新建下载').fontSize(24).fontWeight(FontWeight.Bold).fontColor(T.ink); Text('可直接粘贴带中文说明的分享文本，自动分离多个链接。也支持 URL + Tab + 相对路径 + Tab + 字节大小。').fontSize(14).fontColor(T.muted); TextArea({placeholder:'粘贴下载链接',text:this.input}).height(120).backgroundColor(T.background).borderRadius(12).onChange((value:string)=>{this.inputChanged(value);}); Text('已识别 ' + this.inputCount.toString() + ' 个链接').fontSize(13).fontColor(T.accent); if(this.inputPlatforms) { Text(this.inputPlatforms).fontSize(12).fontColor(T.muted); } Text('路径示例：资料/文件.zip').fontSize(12).fontColor(T.muted); Button(this.busy ? '正在检查…' : '解析并检查').width('100%').height(48).backgroundColor(T.ink).enabled(this.ready && !this.busy).onClick(()=>{this.preview();}); Button('网页授权下载').width('100%').height(44).backgroundColor(T.surface).fontColor(T.accent).enabled(this.ready && !this.busy && this.inputCount===1).onClick(()=>{this.openWeb();}); if(this.previewOpen) { Text(this.previewText).fontSize(14).fontColor(T.ink); Row({space:12}) { Button('取消').backgroundColor(T.line).fontColor(T.ink).onClick(()=>{this.previewOpen=false;}); Button('确认下载').backgroundColor(T.ink).enabled(!this.busy).onClick(()=>{this.confirm();}); } } }.alignItems(HorizontalAlign.Start).padding(T.padding).width('100%').backgroundColor(T.surface).borderRadius(T.radius); Row({space:T.gap}) { this.stat('活动任务',this.stats.active); this.stat('排队文件',this.stats.waiting); }.width('100%'); Row({space:T.gap}) { this.stat('已完成',this.stats.completed); this.stat('失败',this.stats.failed); }.width('100%'); Text('系统托管下载 · 当前原型默认最多同时提交 3 个任务').fontSize(13).fontColor(T.muted); }.alignItems(HorizontalAlign.Start).width('100%').padding(T.padding) }.layoutWeight(1) }
  @Builder taskRow(t: DownloadTask) { Stack({alignContent:Alignment.Start}) { Row().height('100%').width(`${this.percent(t)}%`).backgroundColor(T.progress); Column({space:6}) { Text(t.relativePath).fontSize(16).fontColor(T.ink).maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis}); Text(`${this.displayState(t)} · ${t.total >= 0 ? this.percent(t)+'%' : '大小未知'} · 批次 ${t.batchId.slice(0,8)}`).fontSize(12).fontColor(T.muted); if(t.error) { Text(t.error).fontSize(12).fontColor(T.error); } Row({space:8}) { if(t.status===TaskState.Completed) { Button('导出').fontSize(13).height(36).backgroundColor(T.ink).onClick(()=>{this.exportFile(t.id);}); } else if(t.status===TaskState.Failed && t.provider!=='web') { Button('重试').fontSize(13).height(36).backgroundColor(T.ink).onClick(()=>{this.retry(t.id);}); } else if(t.provider!=='web' && (t.status===TaskState.Pending || t.status===TaskState.Paused || t.status===TaskState.Running || t.status===TaskState.Waiting)) { Button(t.status===TaskState.Paused?'继续':'暂停').fontSize(13).height(36).backgroundColor(T.ink).onClick(()=>{this.toggle(t.id);}); } } }.alignItems(HorizontalAlign.Start).padding(12).width('100%'); }.width('100%').height(128).clip(true).border({width:{bottom:1},color:T.line}) }
  @Builder pagination(count: number) { Row({space:12}) { Button('上一页').enabled(this.page>0).onClick(()=>{this.page--;}); Text(`${this.page+1} / ${Math.max(1,Math.ceil(count/50))}`).fontColor(T.muted); Button('下一页').enabled((this.page+1)*50<count).onClick(()=>{this.page++;}); }.width('100%').justifyContent(FlexAlign.Center) }
  @Builder downloads() { Column({space:12}) { Text(this.tab===2?'文件':'下载').fontSize(30).fontWeight(FontWeight.Bold).fontColor(T.ink); if(this.tab===1) { if(this.batch!=='') { Button('返回全部批次').backgroundColor(T.surface).fontColor(T.ink).onClick(()=>{this.batch='';this.page=0;}); } Text(`${this.stats.completed}/${this.stats.total} 已完成 · ${this.stats.failed} 失败 · ${this.stats.unknown} 待确认`).fontSize(14).fontColor(T.muted); Progress({value:batchPercent(this.stats),total:100,type:ProgressType.Linear}).color(T.accent); if(this.batch!=='') { Row({space:8}) { ForEach(['全部','未完成','完成','失败'],(label:string,index:number)=>{ Button(label).fontSize(12).height(36).backgroundColor(this.filter===index?T.ink:T.surface).fontColor(this.filter===index?Color.White:T.ink).onClick(()=>{this.filter=index; this.page=0;}); },(label:string)=>label) } } } if(this.tab===1 && this.batch==='') { List({space:8}) { ForEach(this.batches.slice(this.page*50,(this.page+1)*50),(item:BatchSummary)=>{ ListItem(){ Column({space:8}) { Text(item.title).fontSize(18).fontWeight(FontWeight.Medium).fontColor(T.ink).maxLines(1).textOverflow({overflow:TextOverflow.Ellipsis}); Text(`独立批次 ${item.id.slice(0,8)} · ${item.stats.completed}/${item.stats.total} 已完成 · ${item.stats.failed} 失败`).fontSize(13).fontColor(T.muted); Progress({value:batchPercent(item.stats),total:100,type:ProgressType.Linear}).color(T.accent); }.alignItems(HorizontalAlign.Start).padding(16).width('100%').backgroundColor(T.surface).borderRadius(12).onClick(()=>{this.batch=item.id;this.page=0;}); } },(item:BatchSummary)=>item.id+':'+item.stats.completed+':'+item.stats.failed+':'+item.stats.active+':'+item.stats.total) }.layoutWeight(1).width('100%'); if(this.batches.length===0) { Text('还没有下载批次').fontColor(T.muted); } this.pagination(this.batches.length); } else if(this.visible().length===0) { Text('这里还没有文件。').fontColor(T.muted).padding(16); Button('新建下载').backgroundColor(T.ink).onClick(()=>{this.tab=0;}); } else { List({space:0}) { ForEach(this.visible().slice(this.page*50,(this.page+1)*50),(task:DownloadTask)=>{ ListItem(){ this.taskRow(task); } },(task:DownloadTask)=>task.id+':'+task.updatedAt.toString()) }.layoutWeight(1).width('100%'); this.pagination(this.visible().length); } }.alignItems(HorizontalAlign.Start).padding(T.padding).width('100%').layoutWeight(1) }
  @Builder body() { Column(){ if(this.notice) { Text(this.notice).fontSize(13).fontColor(T.muted).padding(12).width('100%'); } if(this.tab===0) { this.home(); } else if(this.tab===1 || this.tab===2) { this.downloads(); } else { Column({space:12}) { Text('账号').fontSize(30).fontWeight(FontWeight.Bold); Text('支持平台识别与官方网页授权下载。夸克及 UC 游客、GitHub Release、普通 B 站、Dropbox、PeerTube 自动解析处于测试阶段；其余平台通过官方网页操作，暂不提供账号凭证导出。').fontColor(T.muted); Text('FlowGet 0.0.1-dev · 开发测试版').fontColor(T.muted); }.alignItems(HorizontalAlign.Start).padding(T.padding).layoutWeight(1).width('100%'); } }.layoutWeight(1).height('100%') }
  build() { if(this.webOpen) { this.webPage(); } else { Flex({direction:this.wide?FlexDirection.Row:FlexDirection.Column}) { if(this.wide) { this.nav(); } this.body(); if(!this.wide) { this.nav(); } }.width('100%').height('100%').backgroundColor(T.background).onAreaChange((oldArea:Area,newArea:Area)=>{this.wide=Number(newArea.width)>=720;}) } }
}
