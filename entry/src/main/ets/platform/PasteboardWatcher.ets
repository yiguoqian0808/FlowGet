import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { parseInputs } from '../core/ShareText';
import { platformLabel } from '../providers/Provider';

export class ClipboardMatch {
  text: string = '';
  count: number = 0;
  platforms: string[] = [];
}

let permissionAsked: boolean = false;
let permissionGranted: boolean = false;
let lastPromptedText: string = '';

export async function ensurePasteboardPermission(context: common.UIAbilityContext, interactive: boolean = true): Promise<boolean> {
  if (permissionGranted) return true;
  if (!interactive && permissionAsked) return false;
  permissionAsked = true;
  try {
    const atManager = abilityAccessCtrl.createAtManager();
    const res = await atManager.requestPermissionsFromUser(context, ['ohos.permission.READ_PASTEBOARD']);
    permissionGranted = res.authResults.length > 0 && res.authResults[0] === 0;
    return permissionGranted;
  } catch (_) {
    return false;
  }
}

export function resetLastPrompted(text: string): void {
  lastPromptedText = text;
}

export async function detectClipboardLinks(context: common.UIAbilityContext): Promise<ClipboardMatch | undefined> {
  const ok = await ensurePasteboardPermission(context, !permissionAsked);
  if (!ok) return undefined;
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
