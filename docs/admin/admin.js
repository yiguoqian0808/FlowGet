'use strict';

const $ = id => document.getElementById(id);
const options = {
  download: '全部新下载', direct: '普通链接', quark: '夸克网盘', uc: 'UC 网盘', douyin: '抖音',
  kuaishou: '快手', bilibili: '哔哩哔哩', weibo: '微博', xhs: '小红书', 'github-release': 'GitHub',
  dropbox: 'Dropbox', peertube: 'PeerTube', 'cloud-sync': '云同步', 'clipboard-auto': '自动识别剪贴板'
};
const controls = new Map();
for (const [key, title] of Object.entries(options)) {
  const label = document.createElement('label');
  label.className = 'option';
  const box = document.createElement('input');
  box.type = 'checkbox';
  controls.set(key, box);
  label.append(box, title);
  $('switches').append(label);
}

let token = '';
let busy = false;
let featureRevision = 0;
let versionRevision = 0;
let announcementRevision = 0;
let announcements = [];
const tell = message => { $('status').textContent = message; };

function renderAnnouncements() {
  const list = $('announcement-list');
  list.replaceChildren();
  for (const item of announcements) {
    const row = document.createElement('div');
    row.className = 'announcement-item';
    const content = document.createElement('div');
    const title = document.createElement('strong');
    title.textContent = item.title;
    const body = document.createElement('p');
    body.textContent = item.body;
    const detail = document.createElement('small');
    detail.textContent = item.versionCodes.join('、') + ' · ' + (item.frequency === 'once' ? '只弹一次' : '每次打开');
    content.append(title, body, detail);
    const remove = document.createElement('button');
    remove.type = 'button';
    remove.textContent = '撤回';
    remove.addEventListener('click', async () => {
      if (!confirm('确认撤回这条公告？')) return;
      try {
        const result = await api('announcements', { revision: announcementRevision,
          announcements: announcements.filter(entry => entry.id !== item.id) });
        announcementRevision = result.revision;
        announcements = result.config.announcements;
        renderAnnouncements();
        tell('公告已撤回');
      } catch (error) { tell(error.message); }
    });
    row.append(content, remove);
    list.append(row);
  }
  if (!announcements.length) list.textContent = '暂无公告';
}

function renderMetrics(data) {
  const today = data.days[data.days.length - 1] || { parses: 0, activeUsers: 0, newUsers: 0 };
  $('metric-parses').textContent = today.parses.toLocaleString('zh-CN');
  $('metric-active').textContent = today.activeUsers.toLocaleString('zh-CN');
  $('metric-total').textContent = data.totalUsers.toLocaleString('zh-CN');
  $('metric-new').textContent = today.newUsers.toLocaleString('zh-CN');
  $('metrics-range').textContent = '按北京时间统计 · 自 ' + data.trackingSince + ' 起';
  const rows = data.days.slice().reverse().map(item => {
    const row = document.createElement('tr');
    for (const value of [item.day, item.parses, item.activeUsers, item.newUsers, item.totalUsers]) {
      const cell = document.createElement('td');
      cell.textContent = typeof value === 'number' ? value.toLocaleString('zh-CN') : value;
      row.append(cell);
    }
    return row;
  });
  $('metrics-days').replaceChildren(...rows);
}

async function refreshMetrics() {
  $('metrics-refresh').disabled = true;
  $('metrics-status').textContent = '正在读取统计…';
  try {
    const response = await fetch('/v1/metrics?days=30', {
      cache: 'no-store', headers: { Authorization: 'Bearer ' + token }, signal: AbortSignal.timeout(12000)
    });
    const data = await response.json();
    if (response.status === 401) logout();
    if (!response.ok) throw new Error(data.error || '服务器繁忙，请稍后重试');
    renderMetrics(data);
    $('metrics-status').textContent = '';
  } catch (error) {
    $('metrics-status').textContent = error.name === 'TimeoutError' || error instanceof TypeError ||
      error instanceof SyntaxError ? '服务器繁忙，请稍后重试' : error.message;
  } finally {
    $('metrics-refresh').disabled = false;
  }
}

async function api(config, body) {
  const headers = { Authorization: 'Bearer ' + token };
  if (body) headers['Content-Type'] = 'application/json';
  const response = await fetch('/v1/control?config=' + config, {
    method: body ? 'PUT' : 'GET', cache: 'no-store', headers,
    body: body ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(12000)
  });
  const payload = await response.json();
  if (response.status === 401) logout();
  if (!response.ok) throw new Error(payload.error || '服务器繁忙，请稍后重试');
  return payload;
}

function logout() {
  token = '';
  $('token').value = '';
  $('login').hidden = false;
  $('workspace').hidden = true;
  $('logout').hidden = true;
  tell('');
}

function renderVersion(data) {
  versionRevision = data.revision;
  const config = data.config;
  $('version-state').textContent = config ?
    '已下发 ' + config.versionName + ' · 最低版本号 ' + (config.minSupportedVersionCode || '未设置') :
    '后台尚未下发新版';
  $('version-name').value = config?.versionName ?? '';
  $('version-code').value = config?.versionCode ?? '';
  $('download-url').value = config?.downloadUrl ?? '';
  $('notes').value = config?.notes ?? '';
  $('forced').checked = false;
}

async function perform(event, action) {
  event.preventDefault();
  if (busy) return;
  busy = true;
  const button = event.currentTarget.querySelector('button');
  button.disabled = true;
  try { await action(); }
  catch (error) {
    tell(error.name === 'TimeoutError' || error instanceof TypeError || error instanceof SyntaxError ?
      '服务器繁忙，请稍后重试' : error.message);
  } finally { busy = false; button.disabled = false; }
}

$('login').addEventListener('submit', event => perform(event, async () => {
  token = $('token').value;
  $('token').value = '';
  try {
    const [features, version, announcementData] = await Promise.all([api('features'), api('version'), api('announcements')]);
    featureRevision = features.revision;
    for (const [key, box] of controls) box.checked = features.config.disabled.includes(key);
    renderVersion(version);
    announcementRevision = announcementData.revision;
    announcements = announcementData.config.announcements;
    renderAnnouncements();
    $('login').hidden = true;
    $('workspace').hidden = false;
    $('logout').hidden = false;
    tell('');
    refreshMetrics();
  } catch (error) { token = ''; throw error; }
}));
$('logout').addEventListener('click', () => { if (!busy) logout(); });
$('metrics-refresh').addEventListener('click', () => { refreshMetrics(); });

$('announcement-form').addEventListener('submit', event => perform(event, async () => {
  const versionCodes = $('announcement-versions').value.split(/[,，\s]+/).filter(Boolean).map(Number);
  if (!versionCodes.length || versionCodes.some(code => !Number.isSafeInteger(code) || code < 1)) {
    throw new Error('请输入有效的内部版本号，多个版本用逗号分隔');
  }
  const item = { id: crypto.randomUUID(), title: $('announcement-title').value.trim(),
    body: $('announcement-body').value.trim(), versionCodes,
    frequency: $('announcement-frequency').value };
  if (!confirm('确认向所选版本推送公告？')) return;
  const result = await api('announcements', { revision: announcementRevision,
    announcements: [...announcements, item] });
  announcementRevision = result.revision;
  announcements = result.config.announcements;
  renderAnnouncements();
  $('announcement-form').reset();
  tell('公告已推送');
}));

$('features').addEventListener('submit', event => perform(event, async () => {
  const disabled = [...controls].filter(([, box]) => box.checked).map(([key]) => key);
  const result = await api('features', { revision: featureRevision, disabled });
  featureRevision = result.revision;
  tell('功能状态已保存');
}));

$('version').addEventListener('submit', event => perform(event, async () => {
  const forceUpdate = $('forced').checked;
  const versionCode = Number($('version-code').value);
  if (!confirm(forceUpdate ?
    '确认下发强制更新？低于 ' + versionCode + ' 的客户端必须升级。' : '确认下载地址可用并下发更新提示？')) return;
  const result = await api('version', {
    revision: versionRevision,
    versionCode,
    versionName: $('version-name').value,
    downloadUrl: $('download-url').value,
    notes: $('notes').value,
    forceUpdate
  });
  renderVersion(result);
  tell('更新提示已下发');
}));
