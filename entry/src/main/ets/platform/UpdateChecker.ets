import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { preferences } from '@kit.ArkData';
import { bundleManager, common, OpenLinkOptions, Want } from '@kit.AbilityKit';
import { VersionManifest, mergeUpdatePolicy, parseVersionManifest } from '../core/UpdatePolicy';

export const VERSION_MANIFEST_URLS: string[] = [
  'https://flowget.xn--6or.gay/v1/control?config=version&public=1',
  'https://flowget.xn--6or.gay/version.json',
  'https://yiguoqian0808.github.io/FlowGet/version.json',
  'https://fastly.jsdelivr.net/gh/yiguoqian0808/FlowGet@main/docs/version.json',
  'https://cdn.jsdelivr.net/gh/yiguoqian0808/FlowGet@main/docs/version.json'
];
export const DEFAULT_DOWNLOAD_PAGE = 'https://appgallery.huawei.com/link/invite-test-wap?taskId=19535aa56656406d27c940f3c1fbd87d&invitationCode=NqF6bJSxI8';
const UPDATE_PREF = 'flowget_update';
const SNOOZE_KEY = 'snooze_until';
const POLICY_KEY = 'required_update_policy';
const SNOOZE_MS = 3 * 24 * 60 * 60 * 1000;
const FALLBACK_VERSION_CODE = 1006001;
const FALLBACK_VERSION_NAME = '1.6.1';

export class AppVersionInfo {
  versionCode: number = FALLBACK_VERSION_CODE;
  versionName: string = FALLBACK_VERSION_NAME;
}

export class UpdateCheckResult {
  hasUpdate: boolean = false;
  required: boolean = false;
  currentCode: number = FALLBACK_VERSION_CODE;
  currentName: string = FALLBACK_VERSION_NAME;
  latestCode: number = 0;
  latestName: string = '';
  downloadUrl: string = DEFAULT_DOWNLOAD_PAGE;
  notes: string = '';
  snoozed: boolean = false;
  error: string = '';
}

let updatePref: preferences.Preferences | undefined = undefined;
let knownPolicy = new VersionManifest();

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
    try {
      const saved = await updatePref.get(POLICY_KEY, '');
      if (typeof saved === 'string' && saved) knownPolicy = mergeUpdatePolicy(knownPolicy, parseVersionManifest(saved));
    } catch (_) { /* 损坏的缓存由下一份有效清单恢复。 */ }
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
    const url = baseUrl + (baseUrl.includes('?') ? '&' : '?') + 't=' + Date.now().toString();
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

export async function fetchManifestText(baseUrl: string): Promise<string> {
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

function resultFor(manifest: VersionManifest, local: AppVersionInfo): UpdateCheckResult {
  const res = new UpdateCheckResult();
  res.currentCode = local.versionCode;
  res.currentName = local.versionName;
  res.latestCode = manifest.versionCode;
  res.latestName = manifest.versionName;
  res.downloadUrl = manifest.downloadUrl || DEFAULT_DOWNLOAD_PAGE;
  res.notes = manifest.notes;
  res.required = local.versionCode < manifest.minSupportedVersionCode;
  res.hasUpdate = res.required || manifest.versionCode > local.versionCode;
  return res;
}

export function getCachedRequiredUpdate(): UpdateCheckResult {
  return resultFor(knownPolicy, getCurrentAppVersion());
}

export async function checkForAppUpdate(ignoreSnooze: boolean = false): Promise<UpdateCheckResult> {
  const local = getCurrentAppVersion();
  for (const baseUrl of VERSION_MANIFEST_URLS) {
    let manifest: VersionManifest;
    try {
      manifest = parseVersionManifest(await fetchManifestText(baseUrl));
    } catch (_) {
      continue;
    }
    if (!manifest.downloadUrl) manifest.downloadUrl = DEFAULT_DOWNLOAD_PAGE;
    const merged = mergeUpdatePolicy(knownPolicy, manifest);
    const changed = JSON.stringify(merged) !== JSON.stringify(knownPolicy);
    knownPolicy = merged;
    if (changed && merged.minSupportedVersionCode > 0 && updatePref) {
      try {
        await updatePref.put(POLICY_KEY, JSON.stringify(merged));
        await updatePref.flush();
      } catch (_) { /* 当前进程保留已知的强更要求。 */ }
    }
    const res = resultFor(knownPolicy, local);
    if (!res.required && !ignoreSnooze && await isUpdateSnoozed()) {
      res.snoozed = true;
      res.hasUpdate = false;
    }
    return res;
  }
  const cached = resultFor(knownPolicy, local);
  if (!cached.required) cached.hasUpdate = false;
  cached.error = '无法获取有效的更新信息，请检查网络后重试';
  return cached;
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
