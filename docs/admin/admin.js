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
const tell = message => { $('status').textContent = message; };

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
    const [features, version] = await Promise.all([api('features'), api('version')]);
    featureRevision = features.revision;
    for (const [key, box] of controls) box.checked = features.config.disabled.includes(key);
    renderVersion(version);
    $('login').hidden = true;
    $('workspace').hidden = false;
    $('logout').hidden = false;
    tell('');
  } catch (error) { token = ''; throw error; }
}));
$('logout').addEventListener('click', () => { if (!busy) logout(); });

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
