import { abilityAccessCtrl, bundleManager, common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { pasteboard } from '@kit.BasicServicesKit';
import { parseInputs } from '../core/ShareText';
import { platformLabel } from '../providers/Provider';

export class ClipboardMatch {
  text: string = '';
  count: number = 0;
  platforms: string[] = [];
}

const PREF_NAME = 'flowget_clipboard_prefs';
const KEY_AUTO_ENABLED = 'auto_clipboard_enabled';
const KEY_FIRST_RESOLVE_PROMPTED = 'first_resolve_clip_prompted';

let prefStore: preferences.Preferences | undefined = undefined;
let autoEnabled: boolean = false;
let firstResolvePrompted: boolean = false;
let lastPromptedText: string = '';

/**
 * 仅读取本地持久化开关状态，不触发任何权限弹窗（满足华为应用市场 7.20 审核规范，禁止启动时提前索权）。
 */
export async function initPasteboardWatcher(context: common.UIAbilityContext): Promise<void> {
  if (prefStore) return;
  try {
    prefStore = await preferences.getPreferences(context, PREF_NAME);
    const saved = await prefStore.get(KEY_AUTO_ENABLED, false);
    autoEnabled = saved === true;
    const prompted = await prefStore.get(KEY_FIRST_RESOLVE_PROMPTED, false);
    firstResolvePrompted = prompted === true;
  } catch (_) {
    autoEnabled = false;
    firstResolvePrompted = false;
  }
}

/** 静默检查是否已获得剪贴板读取权限，绝不弹窗。 */
export function hasPasteboardPermission(): boolean {
  try {
    const bundleInfo = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
    const tokenId = bundleInfo.appInfo.accessTokenId;
    const atManager = abilityAccessCtrl.createAtManager();
    const status = atManager.checkAccessTokenSync(tokenId, 'ohos.permission.READ_PASTEBOARD');
    return status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
  } catch (_) {
    return false;
  }
}

export function isAutoClipboardEnabled(): boolean {
  return autoEnabled;
}

/** 首次解析完成后检查：若尚未引导过且未获剪贴板权限（或未开启自动识别），返回 true 弹出应用内引导确认框。 */
export function shouldPromptClipboardAfterResolve(): boolean {
  return !firstResolvePrompted && (!hasPasteboardPermission() || !autoEnabled);
}

export async function markClipboardPrompted(): Promise<void> {
  firstResolvePrompted = true;
  if (prefStore) {
    try {
      await prefStore.put(KEY_FIRST_RESOLVE_PROMPTED, true);
      await prefStore.flush();
    } catch (_) {}
  }
}

/** 仅在用户主动点击「粘贴并识别」、首次解析引导同意或主动开启「剪贴板自动识别」时调用。 */
export async function requestPasteboardPermission(context: common.UIAbilityContext): Promise<boolean> {
  if (hasPasteboardPermission()) return true;
  try {
    const atManager = abilityAccessCtrl.createAtManager();
    const res = await atManager.requestPermissionsFromUser(context, ['ohos.permission.READ_PASTEBOARD']);
    if (res.authResults.length > 0 && res.authResults[0] === 0) {
      return true;
    }
    // 系统未弹出普通授权窗（如此前曾拒绝或被系统抑制）时，自动拉起系统权限设置半模态弹窗。
    const shown = res.dialogShownResults && res.dialogShownResults.length > 0 && res.dialogShownResults[0] === true;
    if (!shown) {
      try {
        const settingRes = await atManager.requestPermissionOnSetting(context, ['ohos.permission.READ_PASTEBOARD']);
        if (settingRes.length > 0 && settingRes[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
          return true;
        }
      } catch (_) {
        // 忽略半模态页拉起异常，回退检查当前真实权限状态
      }
    }
    return hasPasteboardPermission();
  } catch (_) {
    return false;
  }
}

/** 由用户在「设置」页主动切换剪贴板自动识别开关。 */
export async function setAutoClipboardEnabled(context: common.UIAbilityContext, enabled: boolean): Promise<boolean> {
  if (enabled) {
    const granted = await requestPasteboardPermission(context);
    if (!granted) {
      autoEnabled = false;
      if (prefStore) {
        await prefStore.put(KEY_AUTO_ENABLED, false);
        await prefStore.flush();
      }
      return false;
    }
  }
  autoEnabled = enabled;
  if (prefStore) {
    await prefStore.put(KEY_AUTO_ENABLED, enabled);
    await prefStore.flush();
  }
  return autoEnabled;
}

/** 由用户在首页主动点击「粘贴并识别」按钮时触发：按需申请权限并读取当前剪贴板文本。 */
export async function readClipboardOnUserAction(context: common.UIAbilityContext): Promise<string> {
  const granted = await requestPasteboardPermission(context);
  if (!granted) {
    throw new Error('未获得剪贴板读取权限，请在系统设置中开启或手动长按输入框粘贴');
  }
  const board = pasteboard.getSystemPasteboard();
  const data = await board.getData();
  return (data.getPrimaryText() || '').trim();
}

export function resetLastPrompted(text: string): void {
  lastPromptedText = text;
}

/**
 * 前台自动检测：仅当用户已主动开启自动识别且系统已授权时才静默读取，绝不在未开启/未授权时弹窗索权。
 */
export async function detectClipboardLinks(context: common.UIAbilityContext): Promise<ClipboardMatch | undefined> {
  if (!autoEnabled || !hasPasteboardPermission()) return undefined;
  try {
    const board = pasteboard.getSystemPasteboard();
    const data = await board.getData();
    const raw = (data.getPrimaryText() || '').trim();
    if (!raw || raw.length > 8000 || raw === lastPromptedText) return undefined;
    const entries = parseInputs(raw);
    if (entries.length === 0) return undefined;
    const match = new ClipboardMatch();
    match.text = raw;
    match.count = entries.length;
    const labels: string[] = [];
    for (const item of entries) {
      const label = platformLabel(item.url);
      if (!labels.includes(label)) labels.push(label);
    }
    match.platforms = labels;
    lastPromptedText = raw;
    return match;
  } catch (_) {
    return undefined;
  }
}
