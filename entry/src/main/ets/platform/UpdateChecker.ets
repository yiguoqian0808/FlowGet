import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { preferences } from '@kit.ArkData';
import { bundleManager, common, OpenLinkOptions, Want } from '@kit.AbilityKit';

export const VERSION_MANIFEST_URLS: string[] = [
  'https://flowget.xn--6or.gay/version.json',
  'https://yiguoqian0808.github.io/FlowGet/version.json',
  'https://fastly.jsdelivr.net/gh/yiguoqian0808/FlowGet@main/docs/version.json',
  'https://cdn.jsdelivr.net/gh/yiguoqian0808/FlowGet@main/docs/version.json'
];
export const DEFAULT_DOWNLOAD_PAGE = 'https://appgallery.huawei.com/link/invite-test-wap?taskId=19535aa56656406d27c940f3c1fbd87d&invitationCode=NqF6bJSxI8';
const UPDATE_PREF = 'flowget_update';
const SNOOZE_KEY = 'snooze_until';
const SNOOZE_MS = 3 * 24 * 60 * 60 * 1000;
const FALLBACK_VERSION_CODE = 1001002;
const FALLBACK_VERSION_NAME = '1.1.2';

export class AppVersionInfo {
  versionCode: number = FALLBACK_VERSION_CODE;
  versionName: string = FALLBACK_VERSION_NAME;
}

export class UpdateCheckResult {
  hasUpdate: boolean = false;
  currentCode: number = FALLBACK_VERSION_CODE;
  currentName: string = FALLBACK_VERSION_NAME;
  latestCode: number = 0;
  latestName: string = '';
  downloadUrl: string = DEFAULT_DOWNLOAD_PAGE;
  notes: string = '';
  snoozed: boolean = false;
  error: string = '';
}

class VersionManifest {
  versionCode: number = 0;
  versionName: string = '';
  downloadUrl: string = '';
  notes: string = '';
}

let updatePref: preferences.Preferences | undefined = undefined;

export function getCurrentAppVersion(): AppVersionInfo {
  const info = new AppVersionInfo();
  try {
    const bundleInfo = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
    if (bundleInfo && Number.isSafeInteger(bundleInfo.versionCode) && bundleInfo.versionCode > 0) {
      info.versionCode = bundleInfo.versionCode;
    }
    if (bundleInfo && typeof bundleInfo.versionName === 'string' && bundleInfo.versionName.trim()) {
      info.versionName = bundleInfo.versionName.trim();
    }
  } catch (_) {
    // 异常时回退到工程常量
  }
  return info;
}

export async function initUpdateChecker(context: common.UIAbilityContext): Promise<void> {
  if (!updatePref) {
    updatePref = await preferences.getPreferences(context, UPDATE_PREF);
  }
}

export async function isUpdateSnoozed(): Promise<boolean> {
  if (!updatePref) return false;
  try {
    const raw = await updatePref.get(SNOOZE_KEY, 0);
    const until = typeof raw === 'number' ? raw : 0;
    return until > Date.now();
  } catch (_) {
    return false;
  }
}

export async function snoozeUpdateThreeDays(): Promise<void> {
  if (!updatePref) return;
  await updatePref.put(SNOOZE_KEY, Date.now() + SNOOZE_MS);
  await updatePref.flush();
}

async function fetchManifestOnce(baseUrl: string, dohUrl: string): Promise<string> {
  const client = http.createHttp();
  try {
    const url = baseUrl + '?t=' + Date.now().toString();
    const headers: Record<string, string> = { 'Cache-Control': 'no-cache' };
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: headers,
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 4000,
      readTimeout: 6000,
      maxLimit: 262144,
      usingCache: false
    };
    if (dohUrl) {
      options.dnsOverHttps = dohUrl;
    }
    const response = await client.request(url, options);
    if (response.responseCode !== 200 || typeof response.result !== 'string') {
      throw new Error('HTTP ' + response.responseCode.toString());
    }
    return response.result;
  } finally {
    client.destroy();
  }
}

async function fetchManifestText(baseUrl: string): Promise<string> {
  try {
    return await fetchManifestOnce(baseUrl, '');
  } catch (err) {
    const be = err as BusinessError;
    const msg = (typeof be.code === 'number' ? be.code.toString() + ' ' : '') + (typeof be.message === 'string' ? be.message : '');
    if (/resolve|dns|2300006/i.test(msg)) {
      return await fetchManifestOnce(baseUrl, 'https://223.5.5.5/dns-query');
    }
    throw new Error(msg || 'request failed');
  }
}

export async function checkForAppUpdate(ignoreSnooze: boolean = false): Promise<UpdateCheckResult> {
  const local = getCurrentAppVersion();
  const res = new UpdateCheckResult();
  res.currentCode = local.versionCode;
  res.currentName = local.versionName;

  if (!ignoreSnooze && await isUpdateSnoozed()) {
    res.snoozed = true;
    return res;
  }

  let rawJson = '';
  for (const baseUrl of VERSION_MANIFEST_URLS) {
    try {
      const text = await fetchManifestText(baseUrl);
      if (text && text.trim().startsWith('{')) {
        rawJson = text;
        break;
      }
    } catch (_) {
      // 自动切换下一个可用镜像源
    }
  }
  if (!rawJson) {
    res.error = '无法连接更新服务器，请检查网络后重试';
    return res;
  }
  try {
    const manifest = JSON.parse(rawJson) as VersionManifest;
    const remoteCode = typeof manifest.versionCode === 'number' ? manifest.versionCode : Number(manifest.versionCode);
    if (!Number.isSafeInteger(remoteCode) || remoteCode <= 0) {
      res.error = '版本信息格式异常';
      return res;
    }
    res.latestCode = remoteCode;
    res.latestName = typeof manifest.versionName === 'string' && manifest.versionName.trim()
      ? manifest.versionName.trim()
      : remoteCode.toString();
    const rawUrl = typeof manifest.downloadUrl === 'string' ? manifest.downloadUrl.trim() : '';
    res.downloadUrl = /^https:\/\/[^\s]+$/i.test(rawUrl) ? rawUrl : DEFAULT_DOWNLOAD_PAGE;
    res.notes = typeof manifest.notes === 'string' ? manifest.notes.trim() : '';
    res.hasUpdate = remoteCode > local.versionCode;
    return res;
  } catch (_) {
    res.error = '版本信息解析失败，请稍后重试';
    return res;
  }
}

export async function openUpdateDownloadPage(context: common.UIAbilityContext, targetUrl: string): Promise<void> {
  const safeUrl = /^https:\/\/[^\s]+$/i.test(targetUrl.trim()) ? targetUrl.trim() : DEFAULT_DOWNLOAD_PAGE;
  const opts: OpenLinkOptions = { appLinkingOnly: false };
  try {
    await context.openLink(safeUrl, opts);
    return;
  } catch (_) {
    // 降级使用通用 ViewData Want 拉起系统浏览器
  }
  const want: Want = {
    action: 'ohos.want.action.viewData',
    uri: safeUrl
  };
  await context.startAbility(want);
}
