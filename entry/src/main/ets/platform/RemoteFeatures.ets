import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { FeaturePolicy, FeatureUnavailableError, acceptFeaturePolicy, parseFeaturePolicy } from '../core/FeaturePolicy';
import { fetchManifestText } from './UpdateChecker';

const FEATURE_POLICY_URL = 'https://flowget.xn--6or.gay/feature-policy.json';
const CACHE_KEY = 'feature_policy';
let store: preferences.Preferences | undefined = undefined;
let current = new FeaturePolicy();
let inFlight: Promise<boolean> | undefined = undefined;

export async function initRemoteFeatures(context: common.UIAbilityContext): Promise<void> {
  try {
    store = await preferences.getPreferences(context, 'flowget_remote_features');
    const saved = await store.get(CACHE_KEY, '');
    if (typeof saved === 'string' && saved) current = acceptFeaturePolicy(current, parseFeaturePolicy(saved));
  } catch (_) { /* 初次安装或缓存不可读时沿用内置默认值。 */ }
}

async function requestPolicy(): Promise<boolean> {
  try {
    const incoming = parseFeaturePolicy(await fetchManifestText(FEATURE_POLICY_URL));
    const next = acceptFeaturePolicy(current, incoming);
    if (next !== current) {
      current = next;
      if (store) {
        try {
          await store.put(CACHE_KEY, JSON.stringify(current));
          await store.flush();
        } catch (_) { /* 本次运行仍沿用已收到的配置。 */ }
      }
    }
    return true;
  } catch (_) {
    return false;
  } finally {
    inFlight = undefined;
  }
}

export function refreshRemoteFeatures(): Promise<boolean> {
  if (!inFlight) inFlight = requestPolicy();
  return inFlight;
}

export function featureDisabled(key: string): boolean {
  return current.disabled.includes(key);
}

export function requireFeature(key: string, label: string): void {
  if (featureDisabled(key)) throw new FeatureUnavailableError(label + '暂不可用，请稍后重试');
}
