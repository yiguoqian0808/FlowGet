import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { fetchManifestText, getCurrentAppVersion } from './UpdateChecker';

const URL = 'https://flowget.xn--6or.gay/v1/control?config=announcements&public=1';
const KEY = 'acknowledged';

export class AppAnnouncement {
  id: string = '';
  title: string = '';
  body: string = '';
  versionCodes: number[] = [];
  frequency: string = 'once';
}

class AnnouncementFeed {
  announcements: AppAnnouncement[] = [];
}

let pref: preferences.Preferences | undefined = undefined;
let acknowledged: string[] = [];
let shownThisOpen: string[] = [];
let current: AppAnnouncement[] = [];
let inFlight: Promise<void> | undefined = undefined;

export async function initAnnouncements(context: common.UIAbilityContext): Promise<void> {
  try {
    pref = await preferences.getPreferences(context, 'flowget_announcements');
    const raw = await pref.get(KEY, '[]');
    const parsed = JSON.parse(typeof raw === 'string' ? raw : '[]') as string[];
    acknowledged = Array.isArray(parsed) ? parsed.filter((id: string): boolean => typeof id === 'string').slice(-100) : [];
  } catch (_) { acknowledged = []; }
}

export function resetAnnouncementOpen(): void {
  shownThisOpen = [];
}

export function nextAnnouncement(): AppAnnouncement | undefined {
  const code = getCurrentAppVersion().versionCode;
  return current.find((item: AppAnnouncement): boolean =>
    item.versionCodes.includes(code) && !shownThisOpen.includes(item.id) &&
    (item.frequency !== 'once' || !acknowledged.includes(item.id)));
}

export async function acknowledgeAnnouncement(item: AppAnnouncement): Promise<void> {
  if (!shownThisOpen.includes(item.id)) shownThisOpen.push(item.id);
  if (item.frequency !== 'once' || acknowledged.includes(item.id)) return;
  acknowledged.push(item.id);
  acknowledged = acknowledged.slice(-100);
  try {
    if (pref) {
      await pref.put(KEY, JSON.stringify(acknowledged));
      await pref.flush();
    }
  } catch (_) { /* 本次打开仍只展示一次。 */ }
}

async function load(): Promise<void> {
  try {
    const raw = await fetchManifestText(URL);
    const feed = JSON.parse(raw) as AnnouncementFeed;
    if (!feed || !Array.isArray(feed.announcements)) {
      current = [];
      return;
    }
    current = feed.announcements.filter((item: AppAnnouncement): boolean =>
      !!item && typeof item.id === 'string' && typeof item.title === 'string' &&
      typeof item.body === 'string' && Array.isArray(item.versionCodes) &&
      (item.frequency === 'once' || item.frequency === 'every_open')).slice(0, 20);
  } catch (_) {
    current = [];
    /* 公告服务暂不可用时不影响下载，也不展示可能已撤回的旧公告。 */
  }
}

export function refreshAnnouncements(): Promise<void> {
  if (!inFlight) inFlight = load().finally((): void => { inFlight = undefined; });
  return inFlight;
}
