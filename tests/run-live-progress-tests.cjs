// Run the actual controller against simulated Kit APIs. No device, downloads or network involved.
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const ts = process.env.FLOWGET_TSC ? require(path.resolve(process.env.FLOWGET_TSC, '../..')) : require('typescript');
const root = path.join(__dirname, '../entry/src/main/ets');

function load(name, modules, clock) {
  const source = fs.readFileSync(path.join(root, name + '.ets'), 'utf8');
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const exports = {};
  const run = new Function('exports', 'require', 'canIUse', 'Date', 'setTimeout', 'clearTimeout', js);
  run(exports, key => modules[key], cap => cap === 'SystemCapability.LiveView.LiveViewService',
    clock, clock.schedule, clock.cancel);
  return exports;
}

async function setup(apiVersion = 26) {
  let time = 0, bytes = 0;
  const timers = new Map();
  const clock = {
    now: () => time,
    schedule: (fn, ms) => { timers.set(ms, fn); return ms; },
    cancel: id => timers.delete(id)
  };
  const started = [], updated = [], stopped = [], published = [], cancelled = [], released = [];
  const record = list => async data => { list.push(data); return { resultCode: 0 }; };
  const live = {
    isLiveViewEnabled: async () => true,
    startLiveView: record(started), updateLiveView: record(updated), stopLiveView: record(stopped),
    LayoutType: { LAYOUT_TYPE_PROGRESS: 3, LAYOUT_TYPE_DEFAULT: -1 },
    IndicatorType: {}, LineType: {}, CapsuleType: { CAPSULE_TYPE_PROGRESS: 3, CAPSULE_TYPE_TEXT: 1 }, ExtensionType: {}
  };
  const notification = {
    SlotType: {}, ContentType: {}, isNotificationEnabled: async () => true, addSlot: async () => {},
    isSupportTemplate: async () => true, publish: record(published), cancel: record(cancelled)
  };
  const background = {
    startBackgroundRunning: async () => ({ notificationId: 17, continuousTaskId: 42 }),
    stopBackgroundRunning: record(released), on: () => {}, off: () => {}
  };
  const models = load('core/Models', {}, clock);
  const progress = load('core/DownloadProgress', {
    './Models': models, './TransferSpeed': load('core/TransferSpeed', {}, clock)
  }, clock);
  const { LiveProgress } = load('platform/LiveProgress', {
    '../core/DownloadProgress': progress,
    '@kit.BasicServicesKit': { deviceInfo: { sdkApiVersion: apiVersion,
      apiAvailable: apiVersion >= 26 ? version => version === '26.0.0' : undefined } },
    '@kit.PerformanceAnalysisKit': { hilog: { info: () => {} } },
    '@kit.LiveViewKit': { liveViewManager: live },
    '@kit.NotificationKit': { notificationManager: notification },
    '@kit.BackgroundTasksKit': { backgroundTaskManager: background },
    '@kit.ArkData': { preferences: { getPreferences: async () => ({ get: async () => true }) } },
    '@kit.AbilityKit': { wantAgent: {
      OperationType: {}, WantAgentFlags: {}, getWantAgent: async info => info.requestCode
    } }
  }, clock);
  const controller = new LiveProgress({ abilityInfo: { bundleName: 'test' } }, () => bytes);
  await controller.initialize();
  const task = Object.assign(new models.DownloadTask(), {
    id: 'a', total: 100, status: 'running', engineId: 'rcp:a', relativePath: '资料/a.zip'
  });
  function send(at, received) {
    time = at;
    bytes = received;
    controller.sync([task]);
    return controller.publishing;
  }
  return { send, task, live, controller, background, timers, started, updated, stopped, published, cancelled, released };
}

async function main() {
  const a = await setup();
  await a.send(0, 1);
  await a.send(1000, 2);
  await a.send(2000, 11);
  assert.deepEqual(a.published.map(n => n.id), [17, 17, 17]);
  assert.equal(a.started[0].event, 'PROGRESS');
  assert.equal(a.started[0].subEvent, 'DOWNLOAD');
  assert.deepEqual(a.updated.map(n => n.liveViewData.capsule.progress), [11]);
  assert.equal(a.updated[0].liveViewData.capsule.type, 3);
  assert.equal(a.updated[0].liveViewData.capsule.max, 100);
  assert.equal(a.updated[0].liveViewData.capsule.indeterminate, true);
  a.live.getActiveLiveView = async () => a.updated[0];
  assert.match(await a.controller.checkLiveView(), /显示中/);
  a.task.status = 'completed';
  await a.send(3000, 100);
  assert.equal(a.released.length, 1);
  assert.equal(a.stopped[0].liveViewData.primary.layoutData.progress, 100);
  assert.equal(a.stopped[0].liveViewData.primary.clickAction, 2);
  assert.equal(a.stopped[0].liveViewData.capsule.status, -1);
  console.log('PASS RCP system ID, live progress, completion and navigation');

  const b = await setup();
  b.live.startLiveView = async () => { throw { code: 1003500005 }; };
  await b.send(0, 1);
  assert.deepEqual(b.published.map(n => n.id), [17]);
  b.task.engineId = 'managed';
  await b.send(1000, 4);
  assert.equal(b.published[1].id, 202602);
  b.task.status = 'paused';
  await b.send(2000, 4);
  assert.deepEqual(b.cancelled, [202602]);
  await b.controller.refreshPermissionState();
  assert.match(b.controller.statusText(), /1003500005/);
  assert.match(await b.controller.checkLiveView(), /1003500005/);
  console.log('PASS entitlement denial, managed fallback and pause');

  const c = await setup();
  let resume;
  c.live.startLiveView = () => new Promise(resolve => { resume = resolve; });
  c.send(0, 1);
  await new Promise(resolve => setImmediate(resolve));
  c.send(2000, 20);
  c.send(3000, 40);
  resume({ resultCode: 0 });
  await c.controller.publishing;
  assert.deepEqual(c.updated.map(n => n.liveViewData.capsule.progress), [40]);
  c.controller.notifyFileCompleted('资料/a.zip', 100);
  await c.controller.setEnabled(false);
  assert.equal(c.timers.size, 0);
  assert.equal(c.stopped[0].liveViewData.primary.keepTime, 0);
  assert.equal(c.released.length, 1);
  console.log('PASS slow start merges frames, disabling clears banners and both channels');

  const d = await setup();
  d.task.engineId = 'managed';
  d.live.startLiveView = async () => { throw { code: 1003500006 }; };
  d.live.getActiveLiveView = async () => ({ event: 'PROGRESS', sequence: 80 });
  await d.send(0, 4);
  await d.send(1000, 8);
  assert.equal(d.updated[0].sequence, 81);
  d.live.stopLiveView = async () => {
    d.live.stopLiveView = async view => { d.stopped.push(view); return { resultCode: 0 }; };
    throw { code: 1003500008 };
  };
  d.task.status = 'failed';
  d.send(2000, 8);
  await new Promise(resolve => setImmediate(resolve));
  d.timers.get(1100)();
  await d.controller.publishing;
  assert.equal(d.stopped[0].liveViewData.primary.keepTime, 0);
  assert.equal(d.stopped[0].sequence, 82);
  console.log('PASS existing live view sequence recovery and throttled stop retry');

  const e = await setup();
  e.task.total = -1;
  e.background.startBackgroundRunning = async () => { throw { code: 201 }; };
  await e.send(0, 64);
  assert.equal(e.started[0].liveViewData.primary.layoutData.layoutType, -1);
  assert.equal(e.started[0].liveViewData.capsule.content, undefined);
  assert.equal(e.published.length, 0);
  e.task.total = 128;
  await e.send(1000, 68);
  assert.equal(e.updated[0].liveViewData.primary.layoutData.progress, 53);
  e.controller.notifyFileCompleted('资料/a.zip', 128);
  e.controller.notifyFileCompleted('资料/b.zip', 128);
  e.timers.get(2000)();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(e.published.length, 1);
  assert.equal(e.published[0].content.normal.title, '已下载完成 2 个文件');
  console.log('PASS background rejection, unknown size transition and completion coalescing');

  const f = await setup(20);
  f.live.startLiveView = async payload => {
    f.started.push(payload);
    if (f.started.length === 1) throw { code: 401 };
    return { resultCode: 0 };
  };
  await f.send(0, 5);
  await f.send(500, 6);
  await f.send(1000, 7);
  assert.equal(f.started.length, 2);
  assert.equal(f.started[0].subEvent, undefined);
  assert.equal(f.started[1].id, f.started[0].id);
  assert.equal(f.started[1].event, 'PROGRESS');
  assert.equal(f.started[1].liveViewData.capsule.title, '下载 7%');
  assert.equal(f.started[1].liveViewData.primary.layoutData, undefined);
  assert.match(f.controller.statusText(), /简版实况窗提交成功/);
  console.log('PASS API 20 payload and a single simplified retry after 401');

  const g = await setup();
  g.live.startLiveView = async () => ({ resultCode: 4 });
  await g.send(0, 20);
  assert.match(g.controller.statusText(), /胶囊（4）/);
  await g.send(1000, 20);
  assert.equal(g.updated.length, 0);
  await g.send(12000, 20);
  assert.equal(g.updated[0].liveViewData.capsule.type, 1);
  assert.equal(g.updated[0].liveViewData.capsule.title, '下载 20%');
  console.log('PASS partial capsule failure retries without changing transfer progress');

  const h = await setup();
  h.live.isLiveViewEnabled = async () => false;
  await h.send(0, 10);
  assert.equal(h.started.length, 0);
  assert.match(await h.controller.checkLiveView(), /未开启/);
  assert.equal(h.published[0].id, 17);
  console.log('PASS disabled live view is distinguishable from missing entitlement');
}

main().catch(error => { console.error(error); process.exitCode = 1; });
